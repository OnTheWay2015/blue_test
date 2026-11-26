# test_deepseek.ps1
# 强制控制台输出 UTF-8


chcp 65001 | Out-Null
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8


$headers = @{
    "Content-Type" = "application/json"
    "Authorization" = "Bearer sk-74f69216615347faa1e66ac74a399387"
}
$body = @{
    model = "deepseek-flash"
    messages = @( @{role="user"; content="Hello!"} )
    stream = $false
} | ConvertTo-Json

$uri = "https://api.deepseek.com/v1/chat/completions"

try {
    $resp = Invoke-RestMethod -Uri $uri -Method Post -Headers $headers -Body $body
    Write-Host "✅ 调用成功"
    $resp.choices[0].message.content
}
catch {
    Write-Host "❌ 调用失败"
    Write-Host "状态码: $($_.Exception.Response.StatusCode)"
	
	$raw = $_.ErrorDetails.Message
    if ($raw) {
        $errObj = $raw | ConvertFrom-Json
        Write-Host "错误详情：`n"
        $errObj | ConvertTo-Json -Depth 10
    } else {
        Write-Host "异常消息：$($_.Exception.Message)"
    }
	

    #Write-Host "错误详情: $($_.ErrorDetails.Message)"
}




	