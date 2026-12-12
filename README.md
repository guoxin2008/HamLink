# HamLink 📡

**业余无线电全能工具箱** —— 一个为 HarmonyOS（鸿蒙）打造的 HAM 一站式 App：数字通联（FT8 深度解码）、11 类竞赛模式（标准交换码 + Cabrillo 导出）、通联地图、卫星追踪、SSTV、QSL 与日志同步，覆盖通联、观测、记录、户外激活等 24 项功能。

![HarmonyOS](https://img.shields.io/badge/HarmonyOS-NEXT%2FAPI12+-0a0a0a?logo=harmonyos)
![Version](https://img.shields.io/badge/version-v1.1.0-blue)
![License](https://img.shields.io/badge/ft8__lib-MIT-green)

## 📸 界面预览

| 首页仪表盘 | 通联地图 | 世界时钟 |
|:---:|:---:|:---:|
| ![首页仪表盘](docs/home.png) | ![通联地图](docs/map.png) | ![世界时钟](docs/clock.png) |

---

## ✨ 功能特性

### 📡 通联工具
| 功能 | 说明 |
|---|---|
| 电码练习 | 摩尔斯电码转换与侧音播放训练，5–25 WPM 可调 |
| CW 解码器 | 麦克风实时抄收 CW：Goertzel 侧音提取（400–1000 Hz 可调）、自适应阈值与 5–40 WPM 速度跟踪、AR/KN/SK 通信用语支持 |
| FT8 收发一体 | 15 秒时隙对齐收发，**原生 C++ 解码引擎**（LDPC + kissfft），**双遍深度解码**（低门限 + 高迭代，可开关）、**奇偶时隙交替发射**（30s 节奏）、瀑布图、CQ 自动应答状态机、CAT PTT 发射、QSO 自动入日志；FT4/FT2 模式框架已预留 |
| 考试练习 | 集成 HamCQ 社区开源题库（CRAC 2025 年版），A/B/C 类随机练习、模拟考试、多选题支持、错题本与历史记录 |
| 天线计算器 | 输入频率即算偶极/倒V/GP垂直/5-8波/2单元八木尺寸，米/英制双单位，波段快捷选择 |
| 电台控制 | CAT 串口协议连接电台，频率/模式控制 |
| APRS | APRS-IS 连接、位置信标、附近站点与消息收发 |
| SOTA/POTA/IOTA | 户外激活管理，积分统计与筛选 |
| SSTV 编码 | 图片转慢扫描电视音频：Martin M1/M2、Scottie S1/S2/DX、Robot 36/72、Wrasse SC2-180、PD 50–290 全模式 |
| SSTV 解码 | 麦克风实时接收，FFT 自动识别 VIS 头、Goertzel 逐像素还原图像，支持手动锁定模式 |
| 频谱分析器 | 实时 FFT 频谱，验证 SSTV 同步/像素频率与信号质量 |

### 🌍 观测数据
| 功能 | 说明 |
|---|---|
| DX 集群 | Telnet 实时 Spot，频段着色过滤 |
| RBN 监测 | Reverse Beacon Network CW/RTTY 侦听网络，实时查看自己信号被哪些 Skimmer 抄收（数量/SNR/WPM 统计） |
| 传播预测 | hamqsl / NOAA SWPC 数据，SFI、K/A 指数、按频段昼夜预测表，K≥5 地磁暴自动本地告警 |
| 卫星过境 | 常用业余卫星轨道预报，仰角/方位角实时计算，过境前 5 分钟本地提醒（应用退出后仍有效） |
| 竞赛日历 | 全年主流竞赛日程（CQ WW、ARRL、CQ WPX…），模式/频段筛选，开赛前 30 分钟本地提醒 |
| 世界时钟 | UTC/本地时间、日出日落、太阳活动指数、网格定位 |
| 桌面卡片 | 2x2「太阳活动」服务卡片：SFI/K/A 指数、地磁状态实时显示，点击直达 App（长按桌面空白处 → 服务卡片 → HamLink 添加） |

### 📒 记录管理
| 功能 | 说明 |
|---|---|
| 通联日志 | QSO 录入/编辑/删除/多选批量删除，本地 SQLite 存储，ADIF 导入导出，按频段/模式/竞赛筛选 |
| 竞赛模式 | **11 类主流赛事**（CQ WW/WPX/VHF、IARU HF、ARRL DX/10m/VHF/Field Day/Sweepstakes、WAE、自定义），按官方规则定制交换码（CQ 分区 / 序号 001 起 / 网格 / ITU 分区 / 州省+功率 / 类别+分区）；竞赛会话管理（类型 + 起止时间，按窗口统计与导出）；判重与倍数计分；**Cabrillo v3 导出**（UTC 时间、kHz 频率、标准 CONTEST 标识、LOCATION/邮寄地址字段，经系统保存对话框选择路径） |
| QSL 卡片 | QSL 卡片模板生成与状态跟踪（待寄/已寄/已收/确认） |
| 统计分析 | DXCC 实体、VUCC 网格、频段/模式分布统计 |

### 🧰 辅助工具
| 功能 | 说明 |
|---|---|
| 呼号查询 | QRZ/数据库呼号检索，历史缓存 |
| 通联地图 | Canvas 世界地图：拖动平移/双指缩放/双击放大，Maidenhead 网格分级标注、已通联网格高亮、QSO 大圆传播路径、昼夜晨昏线（灰线分析）、DX Spot、卫星轨迹图层 |
| 定位工具 | 系统定位 + 网格坐标（Maidenhead）换算 |
| 云同步 | eQSL / LOTW 同步，一键全量上传 |
| 频段计划 | IARU 频段计划，频率查询归属子段与功率限制 |
| 设置 | 本台呼号/网格等信息配置 |

## 🎨 界面

- **深浅色双主题**：跟随系统自动切换（`resources/base` + `resources/dark` 资源限定符，23 个语义化颜色 token）
- **底部 5 标签导航**（首页 / 通联 / 观测 / 记录 / 更多）：自绘标签栏，手机全宽均分、宽屏限宽居中；功能页由 Navigation 路由表推入，系统标题栏 + 手势返回`n- **wavelog 风格首页**：UTC 时钟、通联地图卡、传播条件（SFI/K/A 与状态评估）、最近通联与统计（通联/网格/DXCC）`n- **QSO 快捷记录浮窗**：数字通联 / CW / 卫星等实时场景中一键补录日志（自动补全时间、DXCC、CQ/ITU 分区）
- **wavelog 风格通联地图**：首页内嵌世界地图（Maidenhead field 网格 + 已通联网格高亮），地图页支持缩放平移与 QSO / 大圆路径 / 昼夜晨昏线 / DX / 卫星 / 网格图层开关

## 🛠 技术栈

- **ArkTS / ArkUI**（声明式 UI，V1 状态管理）
- **C++ NAPI**：FT8 编解码（[ft8_lib](entry/src/main/cpp/ft8_lib)，MIT © Kārlis Goba）+ kissfft
- **关系型数据库**（relationalStore / SQLite）存储 QSO 与配置
- **关键资产存储**（AssetStore Kit）加密保管密码 / API Key 等敏感凭据，读取时自动迁移并清除旧明文
- **Canvas** 自绘世界地图与瀑布图
- **拉模式音频**（`writeData`/`readData` 回调）实现低延迟采集播放

## 📦 环境要求与编译

1. 安装 [DevEco Studio](https://developer.huawei.com/consumer/cn/deveco-studio/) 5.0 及以上（API 12+）
2. 打开项目根目录，等待 hvigor 同步完成
3. 连接 HarmonyOS 设备（需开启开发者模式），配置签名后运行

命令行方式：

```bash
devecocli build          # 构建（产物：entry/build/default/outputs/*.hap）
devecocli run            # 部署到已连接设备并启动
```

## 📁 项目结构

```
HamLink
├── AppScope/                 # 应用级配置
├── entry/
│   └── src/main/
│       ├── cpp/              # C++ 原生层
│       │   ├── ft8_lib/      # FT8 编解码库（MIT）
│       │   ├── ft8_napi.cpp  # FT8 NAPI 接口
│       │   └── lotw_napi.cpp # LOTW 工具
│       ├── ets/
│       │   ├── pages/        # 页面（Index + 首页 + 分类标签页 + 功能页）
│       │   ├── common/       # 业务服务（日志/同步/CAT/卫星/传播…）
│       │   └── audio/        # 音频播放器（侧音/FT8）
│       └── resources/        # base（浅色）/ dark（深色）双主题资源
├── build-profile.json5       # 构建与签名配置
└── hvigorfile.ts
```

## ⚠️ 免责声明

使用本 App 的发信、信标等功能**需要持有所在国家或地区颁发的业余无线电操作执照**，并遵守当地无线电管理法规。APRS / FT8 发送等操作产生的任何后果由使用者自行承担。

## 📜 版本历史

| 版本 | 主要内容 |
|---|---|
| v1.1.0 | 竞赛大版本：11 类主流赛事按官方规则定制交换码（CQ 分区 / 序号 001 起 / Maidenhead 网格 / ITU 分区 / 州省+功率 / 类别+分区 / Sweepstakes 复合码）；竞赛会话管理（类型 + 起止时间、按窗口统计与单独导出）；Cabrillo v3 导出（UTC/kHz/标准 CONTEST 标识/LOCATION 与邮寄地址，系统保存对话框选路径）；竞赛页操作逻辑重构（类型·会话·导出一张卡）；日志页竞赛筛选；通联日志多选批量删除；新增 CQ VHF / IARU HF / ARRL 10m / ARRL VHF 赛事 |
| v1.0.3 | 数字通联大版本：FT8 双遍深度解码（可开关）+ 奇偶时隙交替发射（30s 节奏）；FT4/FT2 模式框架预留；数字/CW/卫星页新增 QSO 快捷记录浮窗（自动补全 DXCC/时间）；底部 5 标签导航（自适应宽屏限宽居中）；首页 wavelog 化（最近通联/传播条件/统计）；频谱页固定控制栏+刷新频率可调；SSTV 解码图保存相册；地图滚动性能根因修复 |
| v1.0.2 | 新增 SSTV 慢扫描电视功能组：全模式编码器（Martin/Scottie/Robot/Wrasse/PD）、实时解码器（FFT VIS 自动识别 + Goertzel 逐像素还原 + 手动锁定）、实时频谱分析器；设置页新增「实验功能」分组（CAT 控制开关，默认关闭，持久化） |
| v1.0.1 | 地图全面重构：setTransform 矩阵渲染、拖动/捏合/双击手势、QSO 大圆传播路径、昼夜晨昏线、海岸线描边、分级网格标注与视野裁剪；地图合规：补全雷州半岛、海南岛、台湾岛、钓鱼岛、赤尾屿等南海诸岛与九段线；卫星提醒 key 分钟取整（修复重新预测后铃铛状态丢失）；首页版本号改为 bundleManager 动态读取；修复考试练习切换题目不刷新；仓库安全清理（签名配置移出公开仓库） |
| v1.0.0 | 全部 21 项功能真机走查通过，v1.0 发布 |
| v0.9.3 | 修复 @Builder 按值传参快照导致的渲染不刷新（传播/天线/时钟/考试 4 页）；频率输入框支持小数（NUMBER_DECIMAL） |
| v0.9.2 | netSocket 域名 DNS 预解析（resolveHost）+ 友好网络错误提示；DX 集群预设服务器更新为大陆可达节点 |
| v0.9.1 | 敏感凭据迁移 AssetStore Kit 关键资产加密存储，自动清理旧明文 |
| v0.9.0 | CW 音频解码器：Goertzel 侧音提取、自适应 WPM 跟踪 |
| v0.8.0 | 2x2「太阳活动」桌面服务卡片；地磁暴告警标签解析修复 |
| v0.7.3 | RBN 反向信标网络信号监测 |
| v0.7.2 | 竞赛开赛提醒 + 地磁暴自动告警 |
| v0.7.1 | 天线计算器 + 卫星过境本地提醒 |
| v0.7.0 | 考试练习（HamCQ 社区 2025 版题库） |
| v0.6.0 | FT8 收发一体：15s 时隙调度 + CQ 自动应答状态机 |
| v0.5.1 | 首个完整版本：世界地图、Maidenhead 网格、通联地图 |

## 📄 开源协议

- 本项目代码仅供学习交流
- [ft8_lib](entry/src/main/cpp/ft8_lib) 遵循其原始 [MIT 协议](entry/src/main/cpp/ft8_lib/LICENSE)（© 2018 Kārlis Goba）
