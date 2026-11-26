# mock_siliconflow.ps1 — 本地假硅基流动端点（TcpListener 版），用于验证 test_deepseek_tools.ps1 的成功路径
# 用法：powershell -ExecutionPolicy Bypass -File mock_siliconflow.ps1 -Mode tool|text [-Port 18999]
# tool 模式返回 tool_calls；text 模式返回纯文本；服务两次请求后退出

param(
    [ValidateSet('tool', 'text')]
    [string] $Mode = 'tool',
    [int]    $Port = 18999
)

function Get-MockJson {
    param([string] $Kind)
    if ($Kind -eq 'tool') {
        return '{"id":"chatcmpl-mock","object":"chat.completion","created":1,"model":"mock","choices":[{"index":0,"finish_reason":"tool_calls","message":{"role":"assistant","content":null,"reasoning_content":"需要查天气","tool_calls":[{"id":"call_1","type":"function","function":{"name":"get_weather","arguments":"{\"city\":\"北京\"}"}}]}}],"usage":{"prompt_tokens":10,"completion_tokens":5,"total_tokens":15}}'
    }
    return '{"id":"chatcmpl-mock","object":"chat.completion","created":1,"model":"mock","choices":[{"index":0,"finish_reason":"stop","message":{"role":"assistant","content":"北京今天晴，约 8 度。","reasoning_content":null}}],"usage":{"prompt_tokens":10,"completion_tokens":8,"total_tokens":18}}'
}

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
$listener.Start()
Write-Host "mock listening on 127.0.0.1:$Port (mode=$Mode)"

for ($i = 0; $i -lt 2; $i++) {
    $client = $listener.AcceptTcpClient()
    $stream = $client.GetStream()
    $stream.ReadTimeout = 5000

    # 读到请求头结束（空行）即可，正文不需要
    $buffer = New-Object byte[] 4096
    $seen   = ''
    try {
        while ($seen -notmatch "`r`n`r`n") {
            $n = $stream.Read($buffer, 0, $buffer.Length)
            if ($n -le 0) { break }
            $seen += [System.Text.Encoding]::ASCII.GetString($buffer, 0, $n)
        }
    } catch { }

    $json = Get-MockJson -Kind $Mode
    $body = [System.Text.Encoding]::UTF8.GetBytes($json)
    $head = "HTTP/1.1 200 OK`r`nContent-Type: application/json; charset=utf-8`r`nContent-Length: $($body.Length)`r`nConnection: close`r`n`r`n"
    $headBytes = [System.Text.Encoding]::ASCII.GetBytes($head)

    $stream.Write($headBytes, 0, $headBytes.Length)
    $stream.Write($body, 0, $body.Length)
    $stream.Flush()
    $client.Close()
}

$listener.Stop()
Write-Host 'mock done'
