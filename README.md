# Auto-JPGPNGtoAVIF-Compressor

 自动调用AV1编码器硬件加速压缩图片到AVIF，适合游戏截图



首先应该安装Node.js环境，然后使用

npm install -g @frostoven/squoosh-cli

安装CPU转码软件包。



然后安装FFmpeg并且正确配置环境变量，确保在命令行在可以直接调用FFmpeg。目前我用的是FFmpeg 8.



## 基本功能

自动识别Intel，AMD和NVIDIA显卡，尝试调用AV1编码硬件加速。

如果失败自动使用squoosh压缩。

如果图片包含阿尔法通道，自动使用squoosh压缩。（因为FFmpeg处理这种图片很容易报错不兼容）。

尽量自动使用YUV444和10bit色，减少画质损失。如果不支持YUV444会自动降级。



## 使用方法

直接在需要处理图片的目录打开命令行，然后执行 ./jtavif.ps1

或者可以直接复制所有代码到powershell命令行窗口。



注：

代码由人类（我）提供思路，然后大量使用Ai编写实际代码。
