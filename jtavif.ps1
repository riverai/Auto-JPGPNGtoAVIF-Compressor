# -----------------------------------------------------------------
# 1. 自动硬件检测与配置区域
# -----------------------------------------------------------------

Write-Host "正在检测显卡硬件..." -ForegroundColor Cyan
$videoControllers = Get-CimInstance Win32_VideoController
$encoderType = $null

# 优先级检测逻辑：NVIDIA -> AMD -> Intel
foreach ($gpu in $videoControllers) {
    if ($gpu.Name -match "NVIDIA") { 
        $encoderType = "nvenc"; 
        Write-Host "  -> 检测到 NVIDIA 显卡: $($gpu.Name)" -ForegroundColor Green
        break 
    }
    elseif ($gpu.Name -match "AMD" -or $gpu.Name -match "Radeon") { 
        $encoderType = "amf"; 
        Write-Host "  -> 检测到 AMD 显卡: $($gpu.Name)" -ForegroundColor Green
        break 
    }
    elseif ($gpu.Name -match "Intel" -or $gpu.Name -match "Arc" -or $gpu.Name -match "Iris") { 
        $encoderType = "qsv"; 
        Write-Host "  -> 检测到 Intel 显卡: $($gpu.Name)" -ForegroundColor Green
    }
}

if (-not $encoderType) {
    Write-Host "警告: 未检测到支持的显卡厂商，将全部使用 CPU (Squoosh) 处理。" -ForegroundColor Yellow
}

# --- 编码质量设置 ---
$globalQuality = 25   # 通用质量参数 (0-51, 越低越好)

# --- Squoosh (CPU) 设置 ---
# "subsample":3 代表 YUV 4:4:4
$squooshArgs = '{"cqLevel":20,"cqAlphaLevel":20,"subsample":3,"tileColsLog2":0,"tileRowsLog2":0,"speed":3,"chromaDeltaQ":false,"sharpness":0,"denoiseLevel":0,"tune":0}'

# -----------------------------------------------------------------

# 2. 目标格式 (给显卡用的)
$targetPixFmt = "yuv444p10le" 

# 预检查 Squoosh
if (-not (Get-Command squoosh-cli -ErrorAction SilentlyContinue)) {
    Write-Host "错误: 未找到 squoosh-cli。请运行 npm install -g @frostoven/squoosh-cli" -ForegroundColor Red
    exit
}

# 定义一个函数方便调用 CPU 处理 (恢复了原生输出)
function Run-Squoosh {
    param($reason, $fileObj)
    Write-Host "  -> $reason 切换到 CPU (Squoosh) 引擎..." -ForegroundColor Yellow
    # 这里去掉了 | Out-Null，保留 Squoosh 的原生进度条输出
    $cmd = "squoosh-cli --avif '$squooshArgs' -d `"$($fileObj.DirectoryName)`" `"$($fileObj.FullName)`""
    Invoke-Expression $cmd 
    Start-Sleep -Seconds 1
}

# 3. 遍历所有图片
foreach ($file in (Get-ChildItem -Path *.jpg,*.jpeg,*.png)) {
    
    $outputFile = Join-Path $file.DirectoryName ($file.BaseName + ".avif")
    
    if (Test-Path $outputFile) {
        Write-Host "跳过: $outputFile (已存在)" -ForegroundColor Gray
        continue
    }

    Write-Host "开始处理: $($file.Name)" -ForegroundColor Cyan

    # 4. 探测格式
    try {
        $pixFmt = (ffprobe -v error -select_streams v:0 -show_entries stream=pix_fmt -of csv=p=0 $file.FullName).Trim()
        Write-Host "  -> 探测到格式: $pixFmt"
    } catch {
        Write-Host "  -> 错误: ffprobe 失败，跳过文件" -ForegroundColor Red
        continue
    }

    # 5. 智能分流逻辑
    
    # 情况 A: 包含透明通道 -> 直接 CPU
    if ($pixFmt -match "a") {
        Run-Squoosh -reason "检测到透明通道" -fileObj $file
        
        # 检查 Squoosh 结果
        if (Test-Path $outputFile) {
            $outputItem = Get-Item $outputFile
            $outputItem.CreationTime = $file.CreationTime
            $outputItem.LastWriteTime = $file.LastWriteTime
            Write-Host "成功: $($outputFile) (Squoosh/已同步时间戳)" -ForegroundColor Green
        } else {
            Write-Host "失败: Squoosh 未生成文件" -ForegroundColor Red
        }

    } 
    # 情况 B: 没显卡 -> 直接 CPU
    elseif (-not $encoderType) {
        Run-Squoosh -reason "未检测到硬件加速" -fileObj $file
        
        if (Test-Path $outputFile) {
            $outputItem = Get-Item $outputFile
            $outputItem.CreationTime = $file.CreationTime
            $outputItem.LastWriteTime = $file.LastWriteTime
            Write-Host "成功: $($outputFile) (Squoosh/已同步时间戳)" -ForegroundColor Green
        } else {
            Write-Host "失败: Squoosh 未生成文件" -ForegroundColor Red
        }
    }
    else {
        # 情况 C: 尝试 GPU 硬件加速
        Write-Host "  -> 纯色图。尝试使用 $encoderType 硬件加速..."
        
        $encoderArgs = ""
        switch ($encoderType) {
            "qsv"   { $encoderArgs = "-c:v av1_qsv -global_quality $globalQuality -preset 4" }
            "nvenc" { $encoderArgs = "-c:v av1_nvenc -cq $globalQuality" }
            "amf"   { $encoderArgs = "-c:v av1_amf -rc cqp -qp $globalQuality" }
        }

        # 尝试执行 FFmpeg (恢复了原生输出，去掉了 -hide_banner -loglevel error)
        $cmdString = "ffmpeg -strict -1 -i `"$($file.FullName)`" -pix_fmt $targetPixFmt -color_range 2 $encoderArgs -frames:v 1 -y `"$outputFile`""
        Invoke-Expression $cmdString

        # 【智能回退机制】
        if ($LASTEXITCODE -ne 0) {
            Write-Host "  -> [警告] 硬件编码失败 (退出代码 $LASTEXITCODE)，尝试自动回退到 CPU..." -ForegroundColor Red
            
            # 删除可能生成的 0kb 坏文件
            if (Test-Path $outputFile) { Remove-Item $outputFile }
            
            # 调用 CPU
            Run-Squoosh -reason "自动回退机制" -fileObj $file
            
            # 检查 CPU 结果
            if (Test-Path $outputFile) {
                $outputItem = Get-Item $outputFile
                $outputItem.CreationTime = $file.CreationTime
                $outputItem.LastWriteTime = $file.LastWriteTime
                Write-Host "成功: $($outputFile) (回退Squoosh/已同步时间戳)" -ForegroundColor Green
            } else {
                Write-Host "失败: CPU 回退处理也失败了" -ForegroundColor Red
            }

        } else {
            # GPU 成功
            $outputItem = Get-Item $outputFile
            $outputItem.CreationTime = $file.CreationTime
            $outputItem.LastWriteTime = $file.LastWriteTime
            Write-Host "成功: $($outputFile) (FFmpeg/已同步时间戳)" -ForegroundColor Green
        }
    }
}

Write-Host "全部处理完毕。"