# PHB110 后置三摄对焦马达驱动（AK7377 / DW9800S）

对应国行一加 11 `PHB110`（项目号 `22811`）、ColorOS 15 `PHB110_15.0.0.831(CN01)` 的三颗后置 VCM 对焦马达：

- 主摄 IMX890：`asahi-kasei,ak7377`（CCI0.0 / `0x74`，VIO=L5N 1.8 V，VAF=L6M 2.8 V）
- 超广角 IMX581：`asahi-kasei,ak7377`（CCI0.1 / `0x74`，VIO=L5N 1.8 V，VAF=L6N 2.8 V）
- 长焦 IMX709：`dongwoon,dw9800s`（CCI1.0 / `0x0c`，VIO=L5N 1.8 V，VAF=L7M 2.8 V）

（前摄 S5K3P9 为定焦镜头，无对焦马达。）

驱动注册标准 V4L2 镜头子设备（`MEDIA_ENT_F_LENS`）和 `V4L2_CID_FOCUS_ABSOLUTE`（0–1023，步进 1，带 `V4L2_CTRL_FLAG_EXECUTE_ON_WRITE`），打开子设备时按原厂顺序上电并初始化，调焦与关机均按 32 码/1 ms 平滑步进以避免机械撞击。
