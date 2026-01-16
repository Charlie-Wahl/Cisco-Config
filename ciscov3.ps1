function Ask-YesNo($prompt) {
    while ($true) {
        Write-Host $prompt
        $input = Read-Host
        if ($input.ToLower() -in @("y","yes")) { return $true }
        if ($input.ToLower() -in @("n","no")) { return $false }
        Write-Host "Please enter yes/no or y/n"
    }
}

function Display-Topology($topologyMap) {
    Write-Host ""
    Write-Host "Device`tInterface`tConnected To`tIP/Mask`tDescription"
    foreach ($key in $topologyMap.Keys) {
        $info = $topologyMap[$key]
        $connected = if ($info.ConnectedDevice) { "$($info.ConnectedDevice)/$($info.ConnectedInterface)" } else { "-" }
        $ipmask = if ($info.IP) { "$($info.IP)/$($info.Mask)" } else { "-" }
        $desc = if ($info.Description) { $info.Description } else { "-" }
        Write-Host "$($info.Device)`t$($info.Interface)`t$connected`t$ipmask`t$desc"
    }
}

Write-Host "Select setup version:"
Write-Host "1) Basic"
Write-Host "2) Full"
Write-Host "3) Auto"
$versionChoice = Read-Host "Enter 1, 2, or 3"
$basicSetup = $false
$fullSetup = $false
$autoSetup = $false
switch ($versionChoice) {
    "1" { $basicSetup = $true }
    "2" { $fullSetup = $true }
    "3" { $autoSetup = $true }
    default { Write-Host "Invalid choice, defaulting to Basic"; $basicSetup = $true }
}

$folderName = Read-Host "Enter folder name to save configurations"
if (-not (Test-Path $folderName)) { New-Item -ItemType Directory -Path $folderName | Out-Null }

$deviceCount = [int](Read-Host "How many devices?")
$devices = @()
$topologyMap = @{}
$passwordsSummary = @()

for ($i=1; $i -le $deviceCount; $i++) {
    Write-Host ""
    Write-Host ("Device ${i}:")
    $name = Read-Host "Hostname (R/S prefix)"
    if ($name.ToUpper().StartsWith("R")) { $type="router" }
    elseif ($name.ToUpper().StartsWith("S")) { $type="switch" }
    else { Write-Host "Hostname must start with R or S"; continue }
    $devices += [PSCustomObject]@{ Name=$name; Type=$type }
}

if ($autoSetup) {
    foreach ($device in $devices) {
        $hostname = $device.Name
        $deviceType = $device.Type
        $intCount = [int](Read-Host "How many interfaces for $hostname?")
        for ($i=1; $i -le $intCount; $i++) {
            $intName = Read-Host "Interface name for $hostname"
            $connected = Ask-YesNo "Is $intName connected to another device?"
            if ($connected) {
                $remoteDevice = Read-Host "Connected device hostname"
                $remoteInterface = Read-Host "Connected interface"
                $topologyMap["${hostname}:${intName}"] = @{
                    Device=$hostname; Interface=$intName;
                    ConnectedDevice=$remoteDevice; ConnectedInterface=$remoteInterface;
                    IP=$null; Mask=$null; Description="Connected to $remoteDevice/$remoteInterface"
                }
            } else {
                $desc = Read-Host "Interface description"
                $topologyMap["${hostname}:${intName}"] = @{
                    Device=$hostname; Interface=$intName;
                    ConnectedDevice=$null; ConnectedInterface=$null;
                    IP=$null; Mask=$null; Description=$desc
                }
            }
        }
    }
}

$exitLoop = $false
while (-not $exitLoop) {
    Write-Host ""
    Write-Host "Main Menu:"
    Write-Host "1) Edit Device"
    Write-Host "2) View Topology"
    Write-Host "3) Generate Configs and Exit"
    $choice = Read-Host "Select option"

    switch ($choice) {

        "1" {
            Write-Host "Devices:"
            for ($d=0; $d -lt $devices.Count; $d++) {
                Write-Host ("$($d+1)) $($devices[$d].Name) ($($devices[$d].Type))")
            }
            $devIndex = [int](Read-Host "Select device number") - 1
            if ($devIndex -lt 0 -or $devIndex -ge $devices.Count) { Write-Host "Invalid device"; break }

            $device = $devices[$devIndex]
            $hostname = $device.Name
            $deviceType = $device.Type

            $enableSecret = Read-Host "Enable secret for $hostname"
            $consolePass = Read-Host "Console password for $hostname"
            $sshEnabled = Ask-YesNo "Enable SSH for $hostname?"
            if ($sshEnabled) {
                $sshUser = Read-Host "SSH username"
                $sshPass = Read-Host "SSH password"
            }

            $passwordsSummary += "Device: $hostname"
            $passwordsSummary += " Enable secret: $enableSecret"
            $passwordsSummary += " Console password: $consolePass"
            if ($sshEnabled) { $passwordsSummary += " SSH user: $sshUser / $sshPass" }

            $interfaceKeys = $topologyMap.Keys | Where-Object { $_ -like "${hostname}:*" }
            foreach ($intKey in $interfaceKeys) {
                $info = $topologyMap[$intKey]

                if ($info.ConnectedDevice) {
                    if ($topologyMap["${info.ConnectedDevice}:${info.ConnectedInterface}"].IP) {
                        $peerIP = $topologyMap["${info.ConnectedDevice}:${info.ConnectedInterface}"].IP
                        $parts = $peerIP.Split('.')
                        $parts[3] = ([int]$parts[3] - 1)
                        $suggestIP = $parts -join '.'
                    } else {
                        $suggestIP = "10.0.0.$([int](Get-Random -Minimum 1 -Maximum 254))"
                    }
                    $maskSuggest = "255.255.255.252"
                    $ipInput = Read-Host "Suggested IP for $hostname $($info.Interface) = $suggestIP/$maskSuggest (y to accept or manual)"
                    if ($ipInput.ToLower() -in @("y","yes")) { $topologyMap[$intKey].IP = $suggestIP; $topologyMap[$intKey].Mask = $maskSuggest }
                    else { 
                        $manualIP = $ipInput
                        $manualMask = Read-Host "Subnet mask (default 255.255.255.252)"; if (-not $manualMask){$manualMask=$maskSuggest}
                        $topologyMap[$intKey].IP = $manualIP; $topologyMap[$intKey].Mask = $manualMask 
                    }
                } else {
                    $manualIP = Read-Host "IP for $hostname $($info.Interface)"
                    $manualMask = Read-Host "Subnet mask (default 255.255.255.0)"; if (-not $manualMask){$manualMask="255.255.255.0"}
                    $topologyMap[$intKey].IP = $manualIP; $topologyMap[$intKey].Mask = $manualMask
                }
            }
        }

        "2" { Display-Topology $topologyMap }

        "3" { $exitLoop = $true }

        default { Write-Host "Invalid option" }

    }
}

foreach ($device in $devices) {
    $hostname = $device.Name
    $deviceType = $device.Type
    $commands = @()

    $commands += "enable"
    $commands += "configure terminal"
    $commands += "service password-encryption"
    $commands += "hostname $hostname"
    $commands += "enable secret $enableSecret"
    if ($sshEnabled) { $commands += "username $sshUser secret $sshPass" }
    $commands += "banner motd ^Unauthorized access prohibited^"
    $commands += "line con 0"
    $commands += " password $consolePass"
    $commands += " login"
    $commands += " exit"

    if ($sshEnabled) {
        $commands += "crypto key generate rsa modulus 1024"
        $commands += "ip ssh version 2"
        $commands += "line vty 0 4"
        $commands += " login local"
        $commands += " transport input ssh"
        $commands += " exit"
    }

    $interfaceKeys = $topologyMap.Keys | Where-Object { $_ -like "${hostname}:*" }
    foreach ($intKey in $interfaceKeys) {
        $info = $topologyMap[$intKey]
        $commands += "interface $($info.Interface)"
        $commands += " description $($info.Description)"
        $commands += " ip address $($info.IP) $($info.Mask)"
        $commands += " no shutdown"
        $commands += " exit"
    }

    $commands += "end"
    $commands += "write memory"

    $filePath = Join-Path $folderName "$hostname.txt"
    $commands | Out-File -FilePath $filePath -Encoding ascii
}

$passwordFilePath = Join-Path $folderName "passwords.txt"
$passwordsSummary | Out-File -FilePath $passwordFilePath -Encoding ascii

Write-Host ""
Write-Host "Interactive Auto Mode Setup Complete!"
Read-Host
