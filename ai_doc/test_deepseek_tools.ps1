# test_deepseek_tools.ps1
# 原 test_deepseek.ps1 的升级版：不再只验证「能不能答」，而是验证「能不能调用 tools」。
#
# 用法：
#   .\test_deepseek_tools.ps1
#   .\test_deepseek_tools.ps1 -Models "Qwen/Qwen3-8B","deepseek-ai/DeepSeek-V4.1-Flash"
#   .\test_deepseek_tools.ps1 -ApiKey "sk-..."      # 或先设置环境变量 $env:SILICONFLOW_API_KEY
#   .\test_deepseek_tools.ps1 -SkipRequired         # 只跑 tool_choice=auto
#   .\test_deepseek_tools.ps1 -ShowRaw              # 额外打印原始请求/响应
#
# 判定逻辑：
#   auto 就返回 tool_calls        -> 完全支持，模型主动用工具
#   仅 required 返回 tool_calls   -> 支持工具，但模型不主动选，需要提示/强制
#   required 报 400               -> 服务端拒绝 tool_choice=required（可能只是限制 required，未必完全不支持 tools）
#   两种都只返回文本              -> 服务端疑似静默忽略 tools，或模型完全不用工具
#
# ⚠ 下面第 36 行回退的明文 key 是原脚本里留的：建议改用环境变量，并尽快到控制台轮换该 key。

[CmdletBinding()]
param(
    [string[]] $Models       = @('Qwen/Qwen3-8B'),
    [string]   $BaseUrl      = 'https://api.siliconflow.cn/v1',
    [string]   $ApiKey       = $env:SILICONFLOW_API_KEY,
    [switch]   $SkipRequired,
    [switch]   $ShowRaw
)

# 强制控制台输出 UTF-8
chcp 65001 | Out-Null
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

# 没有显式传入、环境变量也为空时，回退到原脚本里的 key
if ([string]::IsNullOrWhiteSpace($ApiKey)) {
    $ApiKey = 'sk-wqbrhkcpzfpkddnsxvylxbrifwpfqshmwxpnmwqoaiobaxfe'
}

$headers = @{
    'Content-Type'  = 'application/json; charset=utf-8'
    'Authorization' = "Bearer $ApiKey"
}
$uri = "$BaseUrl/chat/completions"

# 测试用工具：天气是模型「只凭记忆答不准」的信息，最能逼出工具调用
$tools = @(
    @{
        type     = 'function'
        function = @{
            name        = 'get_weather'
            description = '查询指定城市的实时天气。凡是涉及天气的问题，都必须先调用它再回答。'
            parameters  = @{
                type       = 'object'
                properties = @{
                    city = @{ type = 'string'; description = '城市名，例如：北京' }
                }
                required   = @('city')
            }
        }
    }
)

$userPrompt = '北京现在天气怎么样？请调用工具查询后再回答。'

function Get-ToolProbe {
    param(
        [Parameter(Mandatory)][string] $Model,
        [Parameter(Mandatory)][string] $Choice
    )

    $payload = @{
        model       = $Model
        messages    = @( @{ role = 'user'; content = $userPrompt } )
        tools       = $tools
        tool_choice = $Choice
        stream      = $false
    }

    $probe = [pscustomobject]@{
        Model        = $Model
        Choice       = $Choice
        Ok           = $false
        Status       = $null
        FinishReason = $null
        Calls        = @()
        Content      = $null
        Reasoning    = $null
        Error        = $null
        ErrorDetail  = $null
    }

    $body  = $payload | ConvertTo-Json -Depth 12
    # 用 UTF-8 字节发送，避免中文在 5.1 的默认编码下变成问号
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($body)

    if ($ShowRaw) {
        Write-Host "`n----- REQUEST ($Model / tool_choice=$Choice) -----" -ForegroundColor DarkGray
        Write-Host $body -ForegroundColor DarkGray
    }

    try {
        $resp = Invoke-RestMethod -Uri $uri -Method Post -Headers $headers -Body $bytes -TimeoutSec 120

        if ($ShowRaw) {
            Write-Host "----- RESPONSE -----" -ForegroundColor DarkGray
            $resp | ConvertTo-Json -Depth 12 | Write-Host -ForegroundColor DarkGray
        }

        $probe.Ok     = $true
        $probe.Status = 200

        $choice0            = @($resp.choices)[0]
        $msg                = $choice0.message
        $probe.FinishReason = [string]$choice0.finish_reason
        $probe.Calls        = @($msg.tool_calls | Where-Object { $null -ne $_ })
        $probe.Content      = [string]$msg.content
        $probe.Reasoning    = [string]$msg.reasoning_content
    }
    catch {
        $probe.Error = $_.Exception.Message
        if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
            $probe.Status = [int]$_.Exception.Response.StatusCode
        }
        $raw = $_.ErrorDetails.Message
        if ($raw) {
            try   { $probe.ErrorDetail = $raw | ConvertFrom-Json | ConvertTo-Json -Depth 10 }
            catch { $probe.ErrorDetail = $raw }
        } elseif ([string]::IsNullOrWhiteSpace($probe.Error)) {
            $probe.Error = $_.Exception.Message
        }
    }

    return $probe
}

function Show-ToolProbe {
    param([Parameter(Mandatory)] $Probe)

    Write-Host "`n=== $($Probe.Model)  ·  tool_choice=$($Probe.Choice) ===" -ForegroundColor Cyan

    if (-not $Probe.Ok) {
        if ($Probe.Status) {
            Write-Host "❌ 请求失败（HTTP $($Probe.Status)）" -ForegroundColor Red
        } else {
            Write-Host "❌ 请求失败：传输层错误（未拿到 HTTP 响应）" -ForegroundColor Red
        }
        if ($Probe.ErrorDetail) { Write-Host $Probe.ErrorDetail -ForegroundColor DarkYellow }
        elseif ($Probe.Error)   { Write-Host $Probe.Error -ForegroundColor DarkYellow }
        return
    }

    Write-Host "HTTP 200  ·  finish_reason=$($Probe.FinishReason)" -ForegroundColor Green

    if ($Probe.Calls.Count -gt 0) {
        Write-Host "✅ 返回了 $($Probe.Calls.Count) 个 tool_call：" -ForegroundColor Green
        foreach ($call in $Probe.Calls) {
            $name = [string]$call.function.name
            $args = [string]$call.function.arguments
            $note = '参数是合法 JSON'
            try   { $null = $args | ConvertFrom-Json }
            catch { $note = '⚠ 参数不是合法 JSON' }
            Write-Host "   └ $name($args)  [$note]"
        }
    } else {
        Write-Host "⚠ 没有 tool_calls（模型只回了文本）" -ForegroundColor Yellow

        if (-not [string]::IsNullOrWhiteSpace($Probe.Content)) {
            $c = $Probe.Content -replace '\s+', ' '
            if ($c.Length -gt 200) { $c = $c.Substring(0, 200) + '…' }
            Write-Host "   content  : $c"
        }
        if (-not [string]::IsNullOrWhiteSpace($Probe.Reasoning)) {
            $r = $Probe.Reasoning -replace '\s+', ' '
            if ($r.Length -gt 120) { $r = $r.Substring(0, 120) + '…' }
            Write-Host "   reasoning: $r" -ForegroundColor DarkGray
        }
    }
}

Write-Host "Endpoint : $uri"
Write-Host "Models   : $($Models -join ', ')"
Write-Host "Prompt   : $userPrompt"

$verdicts = @()

foreach ($model in $Models) {
    $auto = Get-ToolProbe -Model $model -Choice 'auto'
    Show-ToolProbe -Probe $auto

    $req = $null
    if (-not $SkipRequired) {
        $req = Get-ToolProbe -Model $model -Choice 'required'
        Show-ToolProbe -Probe $req
    }

    $verdict = '⚠ 结论不明确：仅凭 auto 探针无法判定（可去掉 -SkipRequired 再跑）'
    if ($auto.Calls.Count -gt 0) {
        $verdict = '✅ 支持工具调用，且模型会主动调用'
    }
    elseif ($req -and $req.Calls.Count -gt 0) {
        $verdict = '⚠ 支持工具调用，但模型不主动调用（需要提示或强制 tool_choice=required）'
    }
    elseif ($req -and -not $req.Ok -and $req.Status -eq 400) {
        $verdict = '⚠ 服务端拒绝 tool_choice=required，且 auto 没有调用 —— 大概率未开放工具调用（也可能是思考模式限制 required），需查该模型文档'
    }
    elseif ($auto.Ok -and $req -and $req.Ok) {
        $verdict = '❌ auto 与 required 都只返回文本 —— 服务端疑似静默忽略 tools，或该模型不会用工具'
    }
    elseif (-not $auto.Ok -and (-not $req -or -not $req.Ok)) {
        $verdict = '⚠ 探针请求全部失败，无法判定 —— 检查网络、API key、endpoint 与代理设置'
    }

    Write-Host "`n>>> 结论：$verdict" -ForegroundColor Magenta
    $verdicts += [pscustomobject]@{ Model = $model; Verdict = $verdict }
}

Write-Host "`n===== 汇总 =====" -ForegroundColor Cyan
$verdicts | Format-Table -AutoSize
