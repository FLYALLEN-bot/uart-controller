# 🔌 UART Controller

可配置参数的 UART 收发控制器，支持多种数据位宽、校验模式和停止位配置。

## ✨ 特性

- **可配置数据位宽**: 5-bit / 6-bit / 8-bit
- **奇偶校验**: 无校验 / 偶校验 / 奇校验，带错误检测与报告
- **停止位**: 1-bit / 2-bit
- **FIFO 缓冲**: 收发各 16 级深度同步 FIFO
- **RX 中断**: FIFO 水位可配置阈值中断
- **Parity 错误处理**: 错误计数、错误数据捕获、可选错误帧旁路

## 📁 文件结构

```
├── uart_fifo.v    # 同步 FIFO（参数化深度/位宽）
├── uart_tx.v      # 发送模块（TX FSM + FIFO + 校验生成）
├── uart_rx.v      # 接收模块（RX FSM + CDC同步 + FIFO + 校验检测）
└── tb_uart.v      # 随机化验证 Testbench
```

## 🏗️ 模块架构

```
                 ┌──────────────────────┐
   tx_data ─────►│       uart_tx        │──tx_pin──►  ┌──────────────────────┐
   tx_wr_en ────►│  ┌─────┐  ┌───────┐  │            │       uart_rx        │──► rx_data
   ctrl ────────►│  │ TX  │  │  TX   │  │   serial   │  ┌───────┐  ┌─────┐  │──► rx_rd_en
                 │  │FIFO │──│  FSM  │──┼────────────┼──│  RX   │  │ RX  │  │──► rx_int
   tx_full ◄─────│  └─────┘  └───────┘  │   link     │  │  FSM  │──│FIFO │  │
   tx_empty ◄────│                      │            │  └───────┘  └─────┘  │
   tx_busy ◄─────└──────────────────────┘            └──────────────────────┘
```

## 🎛️ 控制寄存器 (ctrl[7:0])

| 位域 | 功能 | 编码 |
|------|------|------|
| `[1:0]` | 数据位宽 | `00`=5, `01`=6, `10`/`11`=8 |
| `[2]` | 停止位 | `0`=1-bit, `1`=2-bit |
| `[3]` | 校验使能 | `0`=禁用, `1`=启用 |
| `[4]` | 校验类型 | `0`=偶校验, `1`=奇校验 |

## 🛡️ RX Parity 错误处理

| 端口 | 方向 | 说明 |
|------|------|------|
| `rx_err_data[7:0]` | out | 出错帧的原始数据 |
| `rx_err_parity` | out | 期望的校验位值 |
| `parity_err_cnt[15:0]` | out | 累计 parity 错误计数 |
| `err_filter_bypass` | in | `1`=错误帧也写入 FIFO（默认丢弃） |

## 🧪 仿真

使用 VCS + SystemVerilog 模式编译：

```bash
vcs -sverilog -full64 -debug_access+all \
    uart_fifo.v uart_tx.v uart_rx.v tb_uart.v \
    -o simv_uart

./simv_uart
```

Testbench 包含 4 个随机化测试阶段：
1. 🎲 **Random Single Byte** - 20 轮随机配置 + 随机数据
2. 📦 **Random Burst** - 10 轮随机 burst 长度批量发送
3. 🔀 **Random Mixed Config** - 15 轮完全随机配置压力测试
4. 🔍 **Exhaustive Config** - 遍历全部 24 种合法配置，每种 3 个随机数据

## ⚙️ 参数

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `CLK_FREQ` | 50 MHz | 系统时钟频率 |
| `UART_BPS` | 115200 | 波特率 |
| `FIFO_DEPTH` | 16 | 收发 FIFO 深度 |
| `INT_THRESH` | 1 | RX 中断触发阈值 |

## 📄 License

MIT
