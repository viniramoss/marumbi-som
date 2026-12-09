<#
.SYNOPSIS
    Diagnóstico do Bluetooth e do áudio num PC de loja que não toca ou "perde" a caixa. Só LÊ; não muda nada
    (a não ser com -TesteManual, que para o agente durante o teste e o liga de novo no fim).

.DESCRIPTION
    Junta num relatório (C:\MarumbiSom-diagnostico\bluetooth-AAAAMMDD-HHmm.txt):
      - todos os adaptadores Bluetooth do PC (USB e internos), driver, data, estado e código de problema.
        Dois adaptadores ligados ao mesmo tempo, ou um adaptador com erro, explicam "o Windows não acha a caixa";
      - se o Windows pode desligar o adaptador para economizar energia (suspensão seletiva de USB);
      - a caixa configurada no SOM, se ela está pareada e se a saída de áudio dela existe e está ativa;
      - os serviços de Bluetooth e áudio do Windows e o serviço do agente;
      - eventos do Windows dos últimos 7 dias: adaptador sumindo e voltando, erros do driver Bluetooth;
      - o que o agente fez no Bluetooth nos últimos 3 dias (tentativas A/B/C, reinícios do adaptador, quando a caixa
        conectou e caiu), com as últimas linhas do log.

    -TesteManual para o serviço MarumbiSom.Agent, pede para conectar a caixa pelo Windows e tocar o som de teste, e
    depois liga o agente de novo. Mostra se o problema existe mesmo sem o agente mexendo no Bluetooth.

.EXAMPLE
    & ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/viniramoss/marumbi-som/<branch>/scripts/diagnostico-bluetooth.ps1').TrimStart([char]0xFEFF)))
#>
[CmdletBinding()]
param(
    [switch] $TesteManual,
    [int] $Dias = 7
)

if ($env:SOM_TESTE_MANUAL -eq '1') { $TesteManual = $true }

$ErrorActionPreference = 'Continue'
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$lines = [System.Collections.Generic.List[string]]::new()
$alerts = [System.Collections.Generic.List[string]]::new()
function Out-Line([string] $Text = '', [string] $Color = 'Gray') { $lines.Add($Text); Write-Host $Text -ForegroundColor $Color }
function Out-Title([string] $Text) { Out-Line ''; Out-Line "== $Text ==" 'Cyan' }
function Out-Alert([string] $Text) { $alerts.Add($Text); Out-Line "  !! $Text" 'Yellow' }
function Try-Run([string] $What, [scriptblock] $Block) {
    try { & $Block } catch { Out-Line "  (não foi possível ler $What`: $($_.Exception.Message))" 'Yellow' }
}
function Get-DevProp($Device, [string] $Key) {
    try { (Get-PnpDeviceProperty -InstanceId $Device.InstanceId -KeyName $Key -ErrorAction Stop).Data } catch { $null }
}

# Fabricantes de adaptadores Bluetooth conhecidos pelo VID do USB.
$vendors = @{
    '33FA' = 'Barrot'; '8087' = 'Intel (interno)'; '0BDA' = 'Realtek'; '0A12' = 'CSR / genérico'; '0A5C' = 'Broadcom'
    '0E8D' = 'MediaTek'; '13D3' = 'IMC / AzureWave'; '0489' = 'Foxconn'; '04CA' = 'Lite-On'; '2357' = 'TP-Link'
    '0B05' = 'ASUS'; '1131' = 'ISSC'; '0CF3' = 'Qualcomm Atheros'; '10D7' = 'Actions'
}
function Get-Vendor([string] $InstanceId) {
    if ($InstanceId -match 'VID_([0-9A-F]{4})') { $v = $Matches[1]; if ($vendors.ContainsKey($v)) { return "$($vendors[$v]) (VID_$v)" } return "VID_$v" }
    return ''
}

Out-Line ("Diagnóstico do Bluetooth do SOM - {0:dd/MM/yyyy HH:mm} - PC {1} - usuário {2}{3}" -f (Get-Date), $env:COMPUTERNAME, $env:USERNAME, $(if ($isAdmin) { ' (admin)' } else { '' })) 'White'
if (-not $isAdmin) { Out-Line '  Rodando sem administrador: alguns eventos podem não aparecer. De preferência, rode como administrador.' 'Yellow' }

Try-Run 'a versão do Windows' {
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $os = Get-CimInstance Win32_OperatingSystem
    Out-Line ("  {0} {1} build {2}.{3}; ligado desde {4:dd/MM/yyyy HH:mm}" -f $cv.ProductName, $cv.DisplayVersion, $cv.CurrentBuild, $cv.UBR, $os.LastBootUpTime)
}

# ---------------------------------------------------------------- Agente e caixa configurada
# Hashtable para os blocos do Try-Run (que rodam em escopo filho) poderem devolver valores.
$S = @{ SpeakerMac = $null; Radios = @() }
Out-Title 'SOM neste PC'
Try-Run 'o serviço do agente' {
    $svc = Get-Service MarumbiSom.Agent -ErrorAction SilentlyContinue
    if ($svc) { Out-Line "  Serviço MarumbiSom.Agent: $($svc.Status)" } else { Out-Alert 'Serviço MarumbiSom.Agent não está instalado.' }
    $exe = (Get-CimInstance Win32_Service -Filter "Name='MarumbiSom.Agent'" -ErrorAction SilentlyContinue).PathName
    if ($exe) {
        $path = $exe.Trim('"').Split('"')[0]
        if (Test-Path $path) { Out-Line "  Versão do agente: $((Get-Item $path).VersionInfo.ProductVersion)" }
    }
}
Try-Run 'a configuração do agente' {
    $cfgPath = Join-Path $env:ProgramData 'MarumbiSom\config.json'
    if (Test-Path $cfgPath) {
        $config = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $speakerMac = $config.Bluetooth.SpeakerAddress
        $S.SpeakerMac = $speakerMac
        $adapterCfg = $config.Bluetooth.AdapterInstanceId
        Out-Line ("  Caixa escolhida: {0}" -f $(if ($speakerMac) { $speakerMac } else { '(nenhuma)' }))
        if (-not $speakerMac) { Out-Alert 'Nenhuma caixa escolhida no Configurar Som: o agente não tem o que conectar.' }
        if ($adapterCfg) { Out-Line "  Adaptador fixado na configuração: $adapterCfg" } else { Out-Line '  Adaptador: detecção automática (o primeiro adaptador USB que o Windows listar)' }
    } else { Out-Alert "Sem $cfgPath." }
}

# ---------------------------------------------------------------- Adaptadores
Out-Title 'Adaptadores Bluetooth'
Try-Run 'os adaptadores' {
    $all = Get-PnpDevice -Class Bluetooth -ErrorAction Stop
    # Rádio = dispositivo Bluetooth ligado direto no barramento (USB\, PCI\, ACPI\...), não os filhos BTHENUM/BTHLE.
    $S.Radios = @($all | Where-Object { $_.InstanceId -notmatch '^(BTH|BTHENUM|BTHLE|BTHLEDEVICE|SWD)\\' -and $_.InstanceId -match '^(USB|PCI|ACPI|UART|SD)\\' })
    if (-not $S.Radios) { Out-Alert 'Nenhum adaptador Bluetooth encontrado (nem desconectado). O adaptador USB não foi reconhecido.' }
    foreach ($r in $S.Radios) {
        $present = Get-DevProp $r 'DEVPKEY_Device_IsPresent'
        $problem = Get-DevProp $r 'DEVPKEY_Device_ProblemCode'
        $drvVer = Get-DevProp $r 'DEVPKEY_Device_DriverVersion'
        $drvDate = Get-DevProp $r 'DEVPKEY_Device_DriverDate'
        $drvProv = Get-DevProp $r 'DEVPKEY_Device_DriverProvider'
        $inf = Get-DevProp $r 'DEVPKEY_Device_DriverInfPath'
        $parent = Get-DevProp $r 'DEVPKEY_Device_Parent'
        Out-Line ("  {0} - {1}" -f $r.FriendlyName, (Get-Vendor $r.InstanceId)) 'White'
        Out-Line ("    Estado: {0}; presente agora: {1}; código de problema: {2}" -f $r.Status, $present, $(if ($problem) { $problem } else { 0 }))
        Out-Line ("    Driver: {0} {1} de {2:dd/MM/yyyy} ({3})" -f $drvProv, $drvVer, $drvDate, $inf)
        Out-Line "    InstanceId: $($r.InstanceId)"
        if ($parent) { Out-Line "    Ligado em: $parent" }
        if ($present -and $r.Status -ne 'OK') { Out-Alert "Adaptador '$($r.FriendlyName)' com estado $($r.Status) (código $problem). Código 43/10 = driver não conseguiu ligar o adaptador; tirar e pôr o USB ou trocar de porta." }
        if ($present -and $drvProv -match 'Microsoft' -and $r.InstanceId -match 'VID_33FA') {
            Out-Alert 'Adaptador Barrot com o driver genérico da Microsoft. Esses adaptadores costumam precisar do driver do fabricante no Windows 10.'
        }
    }
    $active = @($S.Radios | Where-Object { (Get-DevProp $_ 'DEVPKEY_Device_IsPresent') -and $_.Status -eq 'OK' })
    if ($active.Count -gt 1) {
        Out-Alert ("{0} adaptadores Bluetooth ligados ao mesmo tempo. O Windows só usa um; a caixa pode estar pareada no outro e o agente pode reiniciar o errado. Desative o que não for o USB da caixa no Gerenciador de Dispositivos." -f $active.Count)
    }
    $ghosts = @($S.Radios | Where-Object { -not (Get-DevProp $_ 'DEVPKEY_Device_IsPresent') })
    if ($ghosts) { Out-Line ("  {0} adaptador(es) que já estiveram neste PC e não estão ligados agora (normal se trocaram de porta ou de adaptador)." -f $ghosts.Count) }
}

Try-Run 'a economia de energia do USB' {
    $power = Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction Stop
    foreach ($r in $S.Radios | Where-Object { $_.InstanceId -match '^USB\\' }) {
        $p = $power | Where-Object { $_.InstanceName -like "$($r.InstanceId)*" }
        if ($p) {
            if ($p.Enable) { Out-Alert "O Windows pode desligar '$($r.FriendlyName)' para economizar energia (Gerenciador de Dispositivos → adaptador → Gerenciamento de Energia). Isso faz o adaptador sumir." }
            else { Out-Line "  '$($r.FriendlyName)': Windows NÃO desliga para economizar energia." }
        }
    }
    $hubs = $power | Where-Object { $_.InstanceName -match '^USB\\ROOT_HUB' -and $_.Enable }
    if ($hubs) { Out-Line ("  {0} hub(s) USB raiz com economia de energia ligada." -f @($hubs).Count) }
}
Try-Run 'a suspensão seletiva de USB' {
    $q = powercfg /q SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 2>$null
    $ac = ($q | Select-String 'Current AC Power Setting Index|Índice de Configuração de Energia CA Atual|Configuração de Energia CA Atual' | Select-Object -First 1)
    if ($ac -and $ac.ToString() -match '0x0*1\s*$') { Out-Alert 'Suspensão seletiva de USB LIGADA no plano de energia (o harden-store-pc.ps1 desliga).' }
    elseif ($ac) { Out-Line '  Suspensão seletiva de USB desligada no plano de energia.' }
}

# ---------------------------------------------------------------- Caixa
Out-Title 'Caixa pareada e saída de áudio'
Try-Run 'os dispositivos pareados' {
    $speakerMac = $S.SpeakerMac
    $devs = Get-PnpDevice -Class Bluetooth -ErrorAction Stop | Where-Object { $_.InstanceId -match '^BTHENUM\\DEV_([0-9A-F]{12})' }
    if (-not $devs) { Out-Line '  Nenhum dispositivo Bluetooth pareado.' 'Yellow' }
    foreach ($d in $devs) {
        $null = $d.InstanceId -match 'DEV_([0-9A-F]{12})'
        $mac = ($Matches[1] -split '(..)' | Where-Object { $_ }) -join ':'
        $mark = if ($speakerMac -and ($mac -replace ':', '') -eq ($speakerMac -replace '[:-]', '').ToUpper()) { '  <= caixa do SOM' } else { '' }
        $present = Get-DevProp $d 'DEVPKEY_Device_IsPresent'
        Out-Line ("  {0} [{1}] estado {2}, presente {3}{4}" -f $d.FriendlyName, $mac, $d.Status, $present, $mark)
    }
    if ($speakerMac) {
        $plain = ($speakerMac -replace '[:-]', '').ToUpper()
        if (-not ($devs | Where-Object { $_.InstanceId -match $plain })) {
            Out-Alert "A caixa do SOM ($speakerMac) NÃO está pareada neste adaptador. Se o adaptador foi trocado ou reinstalado, o pareamento se perde: parear de novo no Configurar Som."
        }
    }
}
Try-Run 'as saídas de áudio' {
    $ep = Get-PnpDevice -Class AudioEndpoint -ErrorAction Stop | Where-Object { $_.InstanceId -match 'BTHENUM|0002A5|{0.0.0.00000000}' -or $_.FriendlyName -match 'Fone|Headphone|Alto-falante|Speaker|Headset' }
    foreach ($e in $ep) {
        $bt = if ($e.InstanceId -match 'BTHENUM' -or (Get-DevProp $e 'DEVPKEY_Device_EnumeratorName') -eq 'BTHENUM') { ' (Bluetooth)' } else { '' }
        Out-Line ("  {0}{1}: {2}" -f $e.FriendlyName, $bt, $e.Status)
    }
}

# ---------------------------------------------------------------- Serviços
Out-Title 'Serviços do Windows'
foreach ($n in 'bthserv', 'BTAGService', 'BthAvctpSvc', 'Audiosrv', 'AudioEndpointBuilder') {
    $s = Get-Service $n -ErrorAction SilentlyContinue
    if ($s) {
        Out-Line ("  {0} ({1}): {2}, início {3}" -f $s.DisplayName, $n, $s.Status, $s.StartType)
        if ($n -in 'bthserv', 'Audiosrv', 'AudioEndpointBuilder' -and $s.Status -ne 'Running') { Out-Alert "Serviço $n parado." }
    }
}
Try-Run 'outros programas de Bluetooth' {
    $other = Get-CimInstance Win32_Service | Where-Object { $_.DisplayName -match 'Bluetooth|Barrot|BlueSoleil|Widcomm|Toshiba' -and $_.Name -notin 'bthserv', 'BTAGService', 'BthAvctpSvc', 'BluetoothUserService' -and $_.Name -notlike 'BluetoothUserService_*' -and $_.Name -notlike 'DevicesFlowUserSvc*' }
    foreach ($o in $other) { Out-Line ("  Serviço de terceiro: {0} ({1}) {2}" -f $o.DisplayName, $o.Name, $o.State) 'Yellow' }
    $apps = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match 'Bluetooth|Barrot|BlueSoleil' }
    foreach ($a in $apps) { Out-Line ("  Instalado: {0} {1}" -f $a.DisplayName, $a.DisplayVersion) }
}

# ---------------------------------------------------------------- Eventos
Out-Title "Eventos do Windows ligados ao Bluetooth (últimos $Dias dias)"
Try-Run 'os eventos do sistema' {
    $since = (Get-Date).AddDays(-$Dias)
    $bt = Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $since } -ErrorAction Stop |
        Where-Object { $_.ProviderName -match 'BTHUSB|BTHPORT|BthEnum|BthA2dp|Bluetooth|BthMini' }
    if ($bt) {
        foreach ($g in $bt | Group-Object ProviderName, Id | Sort-Object Count -Descending | Select-Object -First 12) {
            $last = $g.Group | Select-Object -First 1
            $msg = ($last.Message -replace '\s+', ' ')
            if ($msg.Length -gt 160) { $msg = $msg.Substring(0, 160) + '…' }
            Out-Line ("  {0}x {1} {2} (último {3:dd/MM HH:mm}): {4}" -f $g.Count, $last.ProviderName, $last.Id, $last.TimeCreated, $msg)
        }
    } else { Out-Line '  Nenhum evento do driver Bluetooth.' }

    # Adaptador sumindo/voltando: Kernel-PnP 400/410 (configurado/iniciado) e UserPnp; e desligamentos/acordar.
    $ids = @($S.Radios | ForEach-Object { $_.InstanceId })
    $pnp = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-PnP'; StartTime = $since } -ErrorAction SilentlyContinue |
        Where-Object { $m = $_.Message; $ids | Where-Object { $m -like "*$_*" } }
    $pnpCfg = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Kernel-PnP/Configuration'; StartTime = $since } -ErrorAction SilentlyContinue |
        Where-Object { $m = $_.Message; $ids | Where-Object { $m -like "*$_*" } }
    $all = @($pnp) + @($pnpCfg) | Where-Object { $_ } | Sort-Object TimeCreated
    if ($all) {
        Out-Line ("  Adaptador configurado/reiniciado pelo Windows {0}x. Dias com mais vezes:" -f $all.Count)
        foreach ($d in $all | Group-Object { $_.TimeCreated.ToString('dd/MM') } | Select-Object -Last 7) { Out-Line ("    {0}: {1}x" -f $d.Name, $d.Count) }
        foreach ($e in $all | Select-Object -Last 8) {
            $msg = ($e.Message -replace '\s+', ' '); if ($msg.Length -gt 140) { $msg = $msg.Substring(0, 140) + '…' }
            Out-Line ("    {0:dd/MM HH:mm:ss} {1}: {2}" -f $e.TimeCreated, $e.Id, $msg)
        }
        $fails = $all | Where-Object { $_.Id -in 411, 412, 420, 441 -or $_.LevelDisplayName -match 'Erro|Error|Aviso|Warning' }
        if ($fails) { Out-Alert ("Windows registrou {0} falha(s) ao ligar o adaptador (Kernel-PnP {1})." -f @($fails).Count, (($fails | Select-Object -ExpandProperty Id -Unique) -join ', ')) }
    }
    $power = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power', 'Microsoft-Windows-Power-Troubleshooter'; Id = 42, 1, 41; StartTime = $since } -ErrorAction SilentlyContinue
    if ($power) { Out-Line ("  PC suspendeu/acordou ou desligou sem aviso {0}x no período (último {1:dd/MM HH:mm})." -f @($power).Count, $power[0].TimeCreated) }
}

# ---------------------------------------------------------------- Log do agente
Out-Title 'O que o agente fez no Bluetooth (últimos 3 dias)'
Try-Run 'os logs do agente' {
    $logDir = Join-Path $env:ProgramData 'MarumbiSom\logs'
    $files = Get-ChildItem $logDir -Filter 'agent-*' -ErrorAction Stop | Sort-Object Name | Select-Object -Last 3
    $tail = [System.Collections.Generic.List[string]]::new()
    foreach ($f in $files) {
        $text = Get-Content $f.FullName -Encoding UTF8 -ErrorAction SilentlyContinue
        if (-not $text) { continue }
        $c = { param($p) @($text | Select-String -Pattern $p -SimpleMatch).Count }
        Out-Line ("  {0}: tentativas A {1}, B {2}, C {3}; adaptador reiniciado {4}x; caixa conectou {5}x, caiu {6}x; 'não encontrada entre os pareados' {7}x; pnputil com erro {8}x; rádio desligado {9}x" -f $f.Name,
            (& $c 'método A'), (& $c 'método B'), (& $c 'método C'), (& $c 'Reiniciando o adaptador Bluetooth'),
            (& $c 'Caixa conectada'), (& $c 'Caixa desconectada'), (& $c 'não encontrada entre os dispositivos pareados'),
            (& $c 'pnputil'), (& $c 'Rádio Bluetooth'))
        $text | Where-Object { $_ -match 'Caixa|caixa|Bluetooth|Rádio|pnputil|adaptador|método|A2DP|endpoint|Som de teste|ERR|FTL' } | ForEach-Object { $tail.Add($_) }
    }
    if ($tail.Count) {
        Out-Line '  Últimas 40 linhas sobre Bluetooth:'
        $tail | Select-Object -Last 40 | ForEach-Object { $l = $_; if ($l.Length -gt 220) { $l = $l.Substring(0, 220) + '…' }; Out-Line "    $l" }
    }
}

# ---------------------------------------------------------------- Teste manual
if ($TesteManual) {
    Out-Title 'Teste manual sem o agente'
    if (-not $isAdmin) { Out-Line '  Precisa de administrador para parar o agente. Rode de novo como administrador.' 'Yellow' }
    else {
        Stop-Service MarumbiSom.Agent -Force -ErrorAction SilentlyContinue
        Out-Line "  Agente parado às $(Get-Date -Format HH:mm:ss)." 'White'
        Write-Host ''
        Write-Host '  1. Ligue a caixa (e desconecte qualquer celular dela).' -ForegroundColor White
        Write-Host '  2. Configurações do Windows → Bluetooth → clique na caixa → Conectar.' -ForegroundColor White
        Write-Host '  3. Abra mmsys.cpl → Reprodução → botão direito na caixa → Testar.' -ForegroundColor White
        Write-Host '  Deixe a caixa conectada uns minutos para ver se ela cai sozinha.' -ForegroundColor White
        Write-Host ''
        $conn = Read-Host '  A caixa CONECTOU pelo Windows? (s/n)'
        $sound = Read-Host '  O Testar SAIU SOM na caixa? (s/n)'
        $drop = Read-Host '  Ela caiu ou sumiu sozinha enquanto esperava? (s/n)'
        Out-Line "  Conectou sem o agente: $conn; saiu som: $sound; caiu sozinha: $drop"
        foreach ($r in $S.Radios) { Out-Line ("  Adaptador agora: {0} {1}" -f $r.FriendlyName, (Get-PnpDevice -InstanceId $r.InstanceId -ErrorAction SilentlyContinue).Status) }
        Start-Service MarumbiSom.Agent -ErrorAction SilentlyContinue
        Out-Line "  Agente ligado de novo às $(Get-Date -Format HH:mm:ss)." 'White'
    }
}

# ---------------------------------------------------------------- Resumo
Out-Title 'Resumo'
if ($alerts.Count) { $alerts | ForEach-Object { Out-Line "  - $_" 'Yellow' } } else { Out-Line '  Nada de errado encontrado nas configurações; ver os eventos e o log acima.' 'Green' }

$outDir = 'C:\MarumbiSom-diagnostico'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$outFile = Join-Path $outDir ("bluetooth-{0:yyyyMMdd-HHmm}.txt" -f (Get-Date))
$lines | Set-Content -Path $outFile -Encoding UTF8
Write-Host ''
Write-Host "Relatório salvo em $outFile" -ForegroundColor Green
Write-Host 'Mande esse arquivo (e o agent-AAAAMMDD.log de hoje, em C:\ProgramData\MarumbiSom\logs) para o desenvolvimento.' -ForegroundColor Green
