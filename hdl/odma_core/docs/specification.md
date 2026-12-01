# odma_core: Specification

## 1. Overview

`odma_core` is the top level of OpenDMA (architecture section 7.5, block CO-1). It instantiates the register
interface `odma_registers`, the channels `odma_mm2s` and `odma_s2mm` and, with `IncludeSg_g`, the Scatter/Gather
engine `odma_sg` of the configuration, connects them through the internal interfaces of the architecture (transfer
command, transfer result, channel control, descriptor engine control, ECC events) and checks the consistency of its
generics. It has no function of its own beyond the wiring, the idle values of a port that the configuration does not
include, the index map of the FT buffers and the detection of the packet starts at the stream ports; its
requirements describe the behaviour of the assembled core as software and the system see it.

This specification covers phase a, Direct Register Mode, phase b, Scatter/Gather Mode with packets of one or
several descriptors and keyhole transfers, and phase c, the control and status streams with the check of the receive
length and the micro DMA configuration (section 3.8).

## 2. Partner behaviour

| Interface | Partner | Behaviour the specification accounts for |
| --- | --- | --- |
| `S_AxiLite_*` | Processor through an AXI4-Lite interconnect | Issues reads and writes independently on the read and write channels, one access per channel at a time; a write of `DMACR.Reset` may come while transfers are in progress; polls `DMASR` and `DMACR.Reset` |
| `M_AxiMm2s_*`, `M_AxiS2mm_*` | Memory through an AXI4 interconnect | As in the specifications of `odma_mm2s` and `odma_s2mm` (section 2): any backpressure and latency, responses in order, OKAY, SLVERR or DECERR |
| `M_AxiSg_*` | Memory with the descriptor chains through an AXI4 interconnect | As in the specification of `odma_sg` (section 2): any backpressure and latency, responses in order, OKAY, SLVERR or DECERR |
| Descriptor chains | Software (the drivers written for \[PG021\]) | As in the specification of `odma_sg` (section 2): rings of 16-word aligned descriptors with `Cmplt` cleared, `CURDESC` written while halted, the tail pointer written after the start and moved while the channel runs |
| `M_Mm2s_*`, `S_S2mm_*` | Stream peers | As in the specifications of `odma_mm2s` and `odma_s2mm`: the MM2S peer may hold `TReady` low for any time, the S2MM peer sends packets of any length and may pause in a packet |
| `Mm2s_Irq`, `S2mm_Irq`, `Ecc_Irq` | Interrupt controller | Level-sensitive, high-active |
| `Mm2s_RstOut`, `S2mm_RstOut` | Stream peers | Take the reset outputs as synchronous high-active resets |
| `M_Cntrl_*`, `S_Sts_*`, `Cntrl_RstOut`, `Sts_RstOut` (phase c) | Control and status stream peers | As in the specifications of `odma_mm2s` and `odma_s2mm` (phase c): the control peer may throttle, the status peer sends one status packet of six words per packet of the S2MM stream, before, during or after the packet; both take their reset outputs as synchronous high-active resets |
| Software in micro mode (phase c) | The drivers written for \[PG021\] in micro mode | Programs transfers of at most `MemWidth` / 8 x burst beats bytes (bare-metal driver: `MaxTransferLen` in `XAxiDma_CfgInitialize`, file `xaxidma.c` of the embeddedsw repository at commit a4dab0553492) at buffer addresses aligned to 4 KB unless the channel has the realignment (`XAXIDMA_MICROMODE_MIN_BUF_ALIGN` in `XAxiDma_SimpleTransfer`); does not read the transferred bytes of the status |

## 3. Requirements

### 3.1 Interfaces

| ID | Requirement | PG021 items |
| --- | --- | --- |
| CO-IF-01 | All ports of the core shall belong to one clock `Clk` and one synchronous high-active reset `Rst`. | `CLK.SYNC` |
| CO-IF-02 | The core shall have the external interfaces of architecture section 6 for phase a: the AXI4-Lite register port with 10 address and 32 data bits, the MM2S AXI4 read master and MM2S stream, the S2MM stream and S2MM AXI4 write master, the interrupt outputs `Mm2s_Irq`, `S2mm_Irq` and `Ecc_Irq` and the reset outputs `Mm2s_RstOut` and `S2mm_RstOut`. | `STRM.MM2S`, `STRM.S2MM`, `IRQ.OUT`, `RST.OUT` |

### 3.2 Configuration

| ID | Requirement | PG021 items |
| --- | --- | --- |
| CO-CF-01 | The core shall have the generics of architecture section 6 with their ranges and defaults; in every configuration of these ranges both channels shall move data with the address width, the length width, the memory and stream widths and the burst sizes of the configuration, and the configuration words of the extension window shall read the values of the generics. | `FEAT.ADDR64`, `FEAT.WIDTH`, `FEAT.LENWIDTH` |
| CO-CF-02 | A configuration without a channel (`IncludeMm2s_g` and `IncludeS2mm_g` false), with `StsCntrlStrm_g`, `UseRxLength_g` or `MicroDma_g` true, or with generics that `coreConfigError` of `odma_pkg` rejects shall stop the elaboration with a message that names the generic. | none (configuration check) |
| CO-CF-03 | The ports of a channel that the configuration does not include shall keep constant idle values: valid and ready outputs, `WLast`, `TLast` and the interrupt output '0', `ArBurst` and `AwBurst` INCR ("01"), `ArCache` and `AwCache` "0011", all other outputs 0; its registers shall read 0 and ignore writes, and the other channel shall work unchanged. | `FEAT.CHANNEL` |

### 3.3 Programming sequences

| ID | Requirement | PG021 items |
| --- | --- | --- |
| CO-SQ-01 | The Direct Register Mode programming sequence of the MM2S channel (\[PG021\] chapter 4: run/stop bit and interrupt enables, address, length as the last write, completion by interrupt or by polling `DMASR.Idle`, `IOC_Irq` cleared by writing one) shall send the bytes of the buffer as one packet on the MM2S stream, at any byte address, for every length from 1 to 2**`LengthWidth_g` - 1 and across 4 KB boundaries. | `SEQ.DR.MM2S` |
| CO-SQ-02 | The Direct Register Mode programming sequence of the S2MM channel shall write the received packet into the buffer at any byte address, write no byte outside the packet, and `S2MM_LENGTH` shall read the received length after the completion. | `SEQ.DR.S2MM` |
| CO-SQ-03 | Both channels shall operate at the same time and independently: transfers of the two channels overlap on the memory ports, and a transfer, a halt or an error of one channel shall not change the transfers of the other. | `SEQ.DR.MM2S`, `SEQ.DR.S2MM` |
| CO-SQ-04 | A halt (`DMACR.RS` written 0) between transfers shall set `DMASR.Halted`, and a following start shall resume the channel with the next programmed transfer. | `*_DMACR.RS` |

### 3.4 Errors and soft reset

| ID | Requirement | PG021 items |
| --- | --- | --- |
| CO-ER-01 | A transfer that ends with an error shall halt its channel with the error flags in its `DMASR` and `Err_Irq` set and raise its interrupt output when `Err_IrqEn` is set: a read or write response SLVERR (`DMASlvErr`; S2MM also `DMAIntErr`) or DECERR (`DMADecErr`; S2MM also `DMAIntErr`), a buffer beyond the top of the address space (`DMADecErr` without a memory access; S2MM also `DMAIntErr`), an S2MM packet longer than its buffer (`DMAIntErr`, no byte beyond the buffer). The MM2S channel shall still send the packet of a transfer with a read error. | `*_DMASR.DMASlvErr`, `*_DMASR.DMADecErr`, `S2MM_DMASR.DMAIntErr`, `*_DMASR.Err_Irq` |
| CO-ER-02 | After an error, the other channel shall continue to execute transfers, and a soft reset shall clear the error flags so that both channels work again. | `*_DMACR.Reset` |
| CO-RS-01 | A soft reset written while both channels have transfers in progress shall complete every AXI transaction already accepted by the memory, start none after it, take no S2MM stream beat while it lasts, hold both reset outputs high while it lasts, return the registers to their reset values and reset both channels, which also cancels an error injection pending in one of their FT buffers; afterwards the core shall execute transfers normally, and no stream beat of the interrupted transfers shall appear. | `*_DMACR.Reset`, `RST.OUT` |

### 3.5 Fault tolerance

| ID | Requirement | PG021 items |
| --- | --- | --- |
| CO-FT-01 | The FT buffers of the channels and of the Scatter/Gather engine shall appear in the extension window at the indices of the `odma_registers` architecture (section 8): 0 MM2S read data, 1 S2MM data, 2 S2MM chunk, 3 S2MM write data, 4 MM2S transfer, 5 MM2S response; with `IncludeSg_g` 6 MM2S descriptor buffer, 7 S2MM descriptor buffer, 8 read data and 9 write data of the descriptor port. An injection at an index shall reach that buffer only; the corrected single error of a transfer through it shall be counted at that index only and set the SEC flag and `Ecc_Irq` when enabled; indices of an excluded channel, the indices 6 to 9 without `IncludeSg_g` and the indices 10 to 15 shall count nothing. Without `ExtRegs_g` the window reads 0 and `Ecc_Irq` stays low. | none (extension) |
| CO-FT-02 | In data mode of the error injection (`ECC_INJECT.Data`), a single error injected at any index shall be corrected, so that data, lengths and results are unchanged; a double error shall corrupt the word of its buffer, which is passed on as read: index 0 and 1 a byte of the stream or of the memory, index 3 a byte written to the memory, index 4 the length of the MM2S packet, index 5 the result code of the MM2S transfer, index 2 the length of the S2MM chunk. | none (extension) |

### 3.6 Scatter/Gather Mode

| ID | Requirement | PG021 items |
| --- | --- | --- |
| CO-SG-01 | With `IncludeSg_g` the core shall contain the Scatter/Gather engine `odma_sg` and its descriptor port `M_AxiSg_*` (AXI4 master, `AddrWidth_g` address bits, 32 data bits), the engine shall issue the transfer commands of both channels, and the consistency checks shall accept `IncludeSg_g` = true; without `IncludeSg_g` the descriptor port shall start no access (its valid and ready outputs '0'). | `MAP.SG` |
| CO-SG-02 | The Scatter/Gather programming sequence of the MM2S channel (\[PG021\] chapter 4: `CURDESC`, run/stop bit and interrupt enables, `TAILDESC`) shall send the buffer of every descriptor with `TXSOF` and `TXEOF` as one packet on the MM2S stream, at any byte address, also across 4 KB boundaries and with descriptors above 32 address bits, write the status of every descriptor (transferred bytes, `Cmplt`), set `IOC_Irq` per packet as the threshold allows and leave `CURDESC` at the tail. | `SEQ.SG.MM2S` |
| CO-SG-03 | The Scatter/Gather programming sequence of the S2MM channel shall write every received packet that fits into the buffer of one descriptor into that buffer, write no byte outside the packet, and write the status of the descriptor with the transferred bytes, `RXSOF`, `RXEOF` and `Cmplt`. | `SEQ.SG.S2MM` |
| CO-SG-04 | Software that processes the completed descriptors and moves the tail pointer while the channels run shall keep both channels working without loss of data, also with backpressure and latency on all memory ports. | `DESCMGMT.TAIL` |
| CO-SG-05 | In cyclic mode both channels shall process their descriptor rings, with the status of every descriptor written in every lap, until they are halted or reset. | `SEQ.CYCLIC` |
| CO-SG-06 | A descriptor fetch answered with SLVERR (`SGSlvErr`) or DECERR (`SGDecErr`), a stale descriptor (`SGIntErr`), a buffer length of 0 (`DMAIntErr` in `DMASR` and in the status) and a status write answered with SLVERR (`SGSlvErr`) or DECERR (`SGDecErr`) shall halt their channel with `Err_Irq`, `CURDESC` at the descriptor of the error and the packets completed before it; a soft reset shall clear the flags so that the channel works again. | `*_DMASR.SGIntErr`, `*_DMASR.SGSlvErr`, `*_DMASR.SGDecErr`, `MM2S_DMASR.DMAIntErr` |
| CO-SG-07 | The interrupt delay shall work through the core: a packet completion that does not reach the threshold starts the delay timer, which sets `Dly_Irq` and raises the interrupt output with `Dly_IrqEn` when it expires; the first stream beat of a packet that starts after that completion stops and clears the timer; a packet that starts before it does not (`odma_registers` interpretation R10). | `*_DMACR.IRQDelay`, `*_DMASR.Dly_Irq` |
| CO-SG-08 | A soft reset in Scatter/Gather Mode shall wait until no descriptor access and no data burst of either channel is outstanding, start none after it, and return the registers to their reset values; afterwards the Scatter/Gather programming sequence shall work. | `*_DMACR.Reset` |

### 3.7 Packets of several buffers and keyhole

| ID | Requirement | PG021 items |
| --- | --- | --- |
| CO-SG-09 | The MM2S channel shall send the buffers of the descriptors from one with `TXSOF` to the next with `TXEOF`, each at any address and of any length, as one contiguous packet (`odma_mm2s` MM-SG-01), with the status of every descriptor written and one packet event for the packet. | `SEQ.SG.MM2S` |
| CO-SG-10 | The S2MM channel shall write a packet over as many buffers of the chain as it needs, with `RXSOF` in the status of the first and `RXEOF` in the status of the last descriptor (`odma_s2mm` S2-SG-01), and a packet without bytes into one buffer with both flags (`odma_sg` SGI-13). | `SEQ.SG.S2MM` |
| CO-SG-11 | With `DMACR.Keyhole` the transfers of the channel shall use FIXED bursts of at most 16 beats at the buffer address with the bits below the memory width cleared: S2MM in Direct Register Mode and in Scatter/Gather Mode, MM2S in Scatter/Gather Mode (interpretation I1). | `*_DMACR.Keyhole` |
| CO-SG-12 | A halt or an error inside an MM2S packet of several descriptors shall end the packet on the stream with `TLast` on the last beat of the last accepted descriptor before `DMASR.Halted` is set (`odma_mm2s` MM-SG-04). | `*_DMACR.RS` |
| CO-SG-13 | A write error of an S2MM buffer reported after the channel has accepted the next buffer shall give the failing descriptor its error status and `S2MM_CURDESC`, the next descriptor the status of a buffer whose packet the halt cut off (none when it received no byte), and no further descriptor a transfer; the channel shall halt with the error flags and work again after a soft reset (`odma_s2mm` S2-RS-03, S2-RS-06, `odma_sg` interpretation SGI-15). | `S2MM_DMASR.DMASlvErr`, `DESC.S2MM_STATUS.Cmplt` |

### 3.8 Requirements of phase c

| ID | Requirement | PG021 items |
| --- | --- | --- |
| CO-CS-01 | With `IncludeSg_g` and `StsCntrlStrm_g` the core shall have the control stream with `Cntrl_RstOut` (with `IncludeMm2s_g`) and the status stream with `Sts_RstOut` (with `IncludeS2mm_g`) of architecture section 6; `Cntrl_RstOut` and `Sts_RstOut` shall follow `Mm2s_RstOut` and `S2mm_RstOut`. In every other configuration these ports shall keep idle values: `TValid`, `TReady`, `TLast`, the data and the reset outputs '0'. | `STRM.CNTRL`, `STRM.STS`, `RST.OUT` |
| CO-CS-02 | The Scatter/Gather programming sequence of the MM2S channel with APP0 to APP4 in the descriptors shall send one control packet per packet with the user application fields of its descriptor with `TXSOF` (`odma_mm2s` MM-CS-02), the data packets as in CO-SG-02 and CO-SG-09, also with a control stream peer that throttles. | `SEQ.SG.MM2S`, `DESC.MM2S_APP`, `STRM.CNTRL` |
| CO-CS-03 | The Scatter/Gather programming sequence of the S2MM channel with the status stream shall write APP0 to APP4 of the status packet of each packet into its descriptor with `RXEOF` and 0 into the APP words of the other descriptors of the packet, whether the status packet comes before, during or after the data packet; descriptor words after APP4 stay unchanged. | `SEQ.SG.S2MM`, `DESC.S2MM_APP`, `DESC.S2MM_APP4`, `STRM.STS` |
| CO-CS-04 | With `UseRxLength_g` a receive length equal to the bytes of the packet shall complete the packet; a different one shall set `DMAIntErr` in `S2MM_DMASR` and in the status of the descriptor with `RXEOF` (`Cmplt` 0, APP0 to APP4 written), set `Err_Irq` and halt the channel; a soft reset shall clear the flags so that the channel works again. | `STRM.RXLENGTH`, `S2MM_DMASR.DMAIntErr`, `DESC.S2MM_STATUS.DMAIntErr` |
| CO-CS-05 | After a halt that cuts off an S2MM packet and a start without a soft reset, the descriptor with `RXEOF` of every later packet shall get the status packet sent for that packet. | `STRM.STS`, `*_DMACR.RS` |
| CO-CS-06 | The control buffer shall appear at index 10 and the status buffer at index 11 of the extension window, with the rules of CO-FT-01; without the streams the indices count nothing. | none (extension) |
| CO-CF-04 | The core shall accept `StsCntrlStrm_g`, `UseRxLength_g` and `MicroDma_g` in every combination with the other generics; `EXT_CONFIG` shall read the functions the core contains: `StsCntrlStrm` = `IncludeSg_g` and `StsCntrlStrm_g`, `UseRxLength` = `IncludeSg_g` and `StsCntrlStrm_g` and `UseRxLength_g` and `IncludeS2mm_g`, `MicroDma` = `MicroDma_g`. | `FEAT.MICRO` |
| CO-MD-01 | With `MicroDma_g` the programming sequences of the micro mode shall work in Direct Register Mode and in Scatter/Gather Mode: transfers of at most one burst of bytes (`BurstBeats` x memory width / 8) at buffer addresses aligned to 4 KB and at unaligned addresses inside a burst, with the results of the normal configuration (interpretation I19 of the architecture). | `FEAT.MICRO` |

## 4. Interpretations

The core adds no interpretation of \[PG021\]; it inherits those of `odma_registers`, `odma_mm2s`, `odma_s2mm` and
`odma_sg` (their specifications, section 4).

## 5. Error conditions

| Condition | Detection | Response |
| --- | --- | --- |
| Inconsistent generics | Assertions of `odma_core` at elaboration | Elaboration stops with a message naming the generic (CO-CF-02) |
| Transfer error of a channel | Result of the channel | Channel halts with its error flags; the other channel continues (CO-ER-01, CO-ER-02) |
| Error of the Scatter/Gather engine (failed descriptor access, stale descriptor, buffer length 0) | `odma_sg` | Channel halts with the engine error flag, `CURDESC` at the descriptor of the error (CO-SG-06) |
| Receive length different from the packet (`UseRxLength_g`) | `odma_sg` against APP4 | `DMAIntErr`, halt (CO-CS-04) |
| Single or double error in an FT buffer | SEC and DED outputs of the buffers | Counted at the index of the buffer (CO-FT-01); the word of a double error is passed on as read (CO-FT-02) |

## 6. Configuration parameters

The generics, their ranges and defaults are those of architecture section 6 ("Generics"). Until phase c,
`StsCntrlStrm_g`, `UseRxLength_g` and `MicroDma_g` must be false, and at least one channel must be included
(CO-CF-02).
