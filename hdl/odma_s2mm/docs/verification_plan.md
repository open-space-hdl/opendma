# odma_s2mm: Verification Plan

## 1. Overview

The channel is verified through its ports: transfer commands and the channel control from the bench, results
collected by a monitor of the harness, the stream port driven by a stream generator of the harness and the memory
port on the AXI memory model of `tb/`. The generator sends the packets the bench queues: byte n of a packet from the
source address a is `odmaMemByte(a + n, seed A)`, a byte that depends on every address bit; it can leave `TValid`
low in a given percentage of the clock cycles, hold the stream and send the `TKeep` cases of S2-ST-02. Before each
transfer the bench fills the buffer and 256 bytes on each side of it with `odmaMemByte(address, seed B)` and sets the
write window of the memory model to the buffer, so that every byte written outside the buffer raises an alert.
After the result the bench compares every byte of the buffer and of the bytes around it through the backdoor: the
written bytes carry the packet, all other bytes keep their pre-fill. A write to a wrong address, also one shifted by
a whole burst, by 256 bytes or by 4 KB, therefore fails. Expected memory contents are computed by the bench, never
by the RTL. The AXI4-Stream VVC of UVVM is not used: its BFM takes at most 32 `TStrb` bits (256 data bits).

## 2. Test configuration

| Testbench | Harness | DUT and environment |
| --- | --- | --- |
| `odma_s2mm_tb` | `odma_s2mm_th` | `odma_s2mm`; AXI memory model instance 0 on `M_Axi_*` with the maximum burst set to `BurstBeats_g`; the stream generator on `S_S2mm_*`; monitors of the result port, of the AW channel (bursts, attributes), of the W channel (gaps between the data beats of a burst), of the B channel and of the ECC events |

| VUnit configuration | `MemWidth_g`, `StreamWidth_g`, `BurstBeats_g`, `AddrWidth_g`, `LengthWidth_g` | Purpose |
| --- | --- | --- |
| `w32_s32` | 32, 32, 16, 32, 26 | Default of PG021 |
| `w64_s8` | 64, 8, 16, 40, 26 | Narrow stream, wide memory |
| `w128_s32` | 128, 32, 256, 64, 26 | Longest burst, 64-bit addresses |
| `w128_s64` | 128, 64, 32, 32, 16 | Stream width 64 |
| `w256_s16` | 256, 16, 8, 48, 20 | Memory width 256, stream width 16 |
| `w256_s128` | 256, 128, 4, 32, 18 | Stream width 128 |
| `w512_s256` | 512, 256, 8, 36, 22 | Stream width 256 |
| `w512_s512` | 512, 512, 2, 32, 14 | Equal widths, shortest burst |
| `w1024_s8` | 1024, 8, 2, 32, 8 | Widest ratio, shortest length width |
| `w1024_s1024` | 1024, 1024, 256, 64, 12 | Widest stream and memory, bursts limited by 4 KB (32 beats) |
| `s_w64_s8`, `s_w256_s16`, `s_w32_s32`, `s_w128_s64`, `s_w256_s128`, `s_w512_s256`, `s_w512_s512`, `s_w1024_s8`, `s_w1024_s1024` | as the configuration without `s_`, `Split_g` true | The stream split with every stream width (1 to 128 byte lanes), the shortest length width (several discard segments per packet) and bursts limited by 4 KB |
| `t_w32_s32`, `t_w512_s256` | as the configuration without `t_`, `Split_g` and `Status_g` true | The status stream (phase c) |

Every configuration has a data buffer of four bursts (`BufferBeats_g` = 4 x `BurstBeats_g` x `MemWidth_g` /
`StreamWidth_g`); together the configurations simulate every memory width and every stream width, also with the
split. The tests of phase a run in every configuration, except two that need a packet in the data buffer before its
command or a packet longer than its buffer: TC-S2-07 and TC-S2-08 run only without `Split_g`. With `Split_g` neither
can occur: the split takes no stream beat while no segment is active, and a segment exists only for an accepted
command, so no data enters the data buffer before its command; and a segment is never longer than the buffer of its
command, so a packet longer than the buffer continues in the next buffer (S2-SG-01) instead of overflowing. The
tests of Scatter/Gather Mode (TC-S2-17 to TC-S2-19 and TC-S2-24) run in the `s_` configurations; TC-S2-25 runs in
`w32_s32` only, since it calls the package function for every configuration of the generic ranges; the halt sweep
TC-S2-21 runs in `w32_s32` and `w512_s512` (2-beat chunks) and in `s_w64_s8` and `s_w512_s512`, the narrowest and
the widest lag of the split (two beats of 8 and of 512 bits); TC-S2-22, TC-S2-23, TC-S2-26 and TC-S2-27 run in
every configuration, their steps with packets over several buffers with `Split_g`; TC-S2-28 needs its packets in
the data buffer before their commands and runs without `Split_g`, in the seven configurations where two chunks and
a byte fit into the longest length and the feeder needs more clock cycles for a chunk than the command part for
the start of the next transfer (all except `w512_s512` with chunks of two beats, `w1024_s8` and `w1024_s1024`);
lengths are limited to 2**`LengthWidth_g` - 1.

Every test case ends with the check of the W monitor: no clock cycle with `WReady` '1' and `WValid` '0' between two
data beats of a burst (S2-WR-07), in every configuration, with the high-latency writes of a memory wider than the
stream and the low-latency writes of equal widths.

Short chunks (S2-ST-04, architecture section 4.2): a buffer that starts inside a stream word has chunks of
`ChunkBeats` - `MemWidth_g` / `StreamWidth_g` beats in the configurations of the table below, of `ChunkBeats`
beats in all others. TC-S2-24 and TC-S2-25 take the expected chunks from this table, not from the RTL.

| `MemWidth_g` / `StreamWidth_g` | B (beats of a burst, at most the beats of 4 KB) | Short chunks |
| --- | --- | --- |
| 1 (equal widths) | 2 to 256 | No |
| 2 to 128 | 2, 4 | No |
| 2 to 128 | 8 to 256 | Yes |

Clock 100 MHz. Simulators: GHDL; QuestaSim on the head of every release branch: the full regression once, with code
coverage when the sources changed since the last QuestaSim run.

## 3. Test cases

| Test ID | Description | Requirements |
| --- | --- | --- |
| `test_aligned` (TC-S2-01) | Packets of 1 byte, one beat, one chunk, one chunk plus one byte and 3.5 chunks into aligned buffers of the packet length and of a larger length; memory compared byte for byte, the bytes around the buffer unchanged; one result per command with the bytes and the end of packet | S2-IF-02, S2-ST-03, S2-WR-01, S2-WR-02, S2-RS-01 |
| `test_unaligned` (TC-S2-02) | Every start offset within a memory word combined with packet lengths from 1 to three memory words; write window = the buffer | S2-WR-01, S2-WR-02 |
| `test_keep` (TC-S2-03) | Last beats with every number of valid bytes, a last beat without valid bytes after a full chunk and after a partial chunk, `TKeep` of non-last beats with deasserted bits (ignored), a last beat with a gap in `TKeep` (bytes up to the gap) | S2-ST-02 |
| `test_bursts` (TC-S2-04) | Buffers that start shortly before a 4 KB boundary and span several boundaries; the memory model checks every burst against 4 KB and `BurstBeats_g` (no alert allowed); `AwSize`, `AwBurst`, `AwLock`, `AwCache` and `AwProt`; every burst has all its data in the master: no clock cycle with `WValid` low and `WReady` high between two data beats of a burst (also checked at the end of every test case) | S2-IF-01, S2-WR-03, S2-WR-07 |
| `test_backpressure` (TC-S2-05) | 20 packets of random length with random gaps of the stream and 50 % stall and a latency of 30 cycles in the memory model; data identical | S2-WR-01, S2-ST-03 |
| `test_throughput` (TC-S2-06) | A packet of 64 chunks (at most the longest length) with a ready memory and a stream without gaps, into an aligned buffer, into one at the stream width above a burst boundary and into one 1 byte above: with chunks of at least 64 beats the channel takes at least 0.9 beats per clock cycle from the first to the last accepted stream beat of the aligned buffer; with `Split_g` the buffer at the stream width takes at most 2 % more clock cycles than the aligned one when it holds at least 16 chunks; all rates are logged and listed in the verification report | S2-WR-05, S2-ST-04, S2-WR-07 |
| `test_early_data` (TC-S2-07) | A packet arrives before the command: it waits in the data buffer and is written after the command; with the channel halted the input is not ready | S2-ST-01, S2-IF-03 |
| `test_overflow` (TC-S2-08) | A packet longer than the buffer by one byte and by several chunks: the bytes that fit are written, nothing beyond the buffer (window), the rest discarded up to `TLast`, the next packet is written correctly by the next command; the result carries the internal error before the `TLast` of a long rest arrives | S2-RS-02, S2-RS-04, S2-WR-02 |
| `test_write_errors` (TC-S2-09) | SLVERR on the first burst and DECERR on the burst of the fourth chunk of a packet of eight chunks: the result carries an error code and no end of packet, the last chunk of the packet keeps its pre-fill (no write after the error), the rest of the packet is discarded, the next packet is written correctly. SLVERR on the first chunk of a packet whose source stops before its `TLast`, so that the flush of the rest (with the split: the discard in S2-1) waits for data that does not come: without the split the channel is not stopped while `Run` is '1'; after the fall of `Run`, `Stopped` within 1000 clock cycles; after the drain and the core reset, which also resets the stream source as `S2mm_RstOut` of `odma_core` resets the stream peer (the reset output for the S2MM stream peer of PG021), the next packet is written correctly | S2-RS-03, S2-RS-04, S2-HA-01, S2-HA-02 |
| `test_beyond_top` (TC-S2-10) | A buffer ending at the top of the address space is written; a buffer one byte longer and a buffer length of 0 cause no write burst, take no stream data and give the decode error and the internal error with 0 bytes and without the start of a packet; the waiting packet (in the data buffer, with `Split_g` at the stream port) is written by the next transfer, with the start of the packet | S2-WR-04, S2-WR-06 |
| `test_halt` (TC-S2-11) | `Run` falls before the packet: result with 0 bytes; inside the packet: the complete chunks written, the rest discarded up to `TLast`, result without the end of packet, `Stopped` before the `TLast` of the rest; a halt in the clock cycle after the last beat of the packet, while its descriptor is stored but not yet at the output of the chunk buffer (with the split: while the end of the packet is still in the split): normal result; data of a later packet received before the halt is discarded and the next packet after the restart is written completely (with the split the later packets wait at the stream port through the halt, and each one fills the buffer of its command after the restart); with the split the halt comes two beats later, the beats that the split holds; a halt inside a packet whose source then stalls, a command after the restart and the fall of `Run` before the rest arrives: `Stopped` while the rest is discarded and within 1000 clock cycles after the second halt, a result of 0 bytes; after the second restart the rest arrives with no command pending, and the next packet, longer than the buffer of the halted transfer, is complete and alone in the buffer of the next command | S2-HA-01, S2-HA-03, S2-ST-01 |
| `test_drain` (TC-S2-12) | `Drain` rises while chunks are being written and the stream sends: the input stops, the writes given to the master complete (all bursts answered, no burst without data), no result, `Stopped` rises; after the core reset, `Drain` while the rest of a failed packet is flushed (SLVERR on the first chunk, the source holding the rest; without `Split_g` the flush waits for it): `Stopped`, no further result, every burst answered, the next packet after the core reset correct | S2-HA-02 |
| `test_ecc` (TC-S2-13) | Single and double errors injected into each of the three buffers; the packet waits 200 clock cycles before its command, without the split in the buffers with its first words at their outputs, with the split at the stream port, and the pending injection applies to the first word written: correct data and one `Ecc_Sec` pulse of the buffer for a single error, one `Ecc_Ded` pulse for a double error; correct data and one `Ecc_Sec` pulse for a single error on a data bit (data mode) | S2-FT-01 |
| `test_longest_back_to_back` (TC-S2-16) | Three transfers of the longest length (at most 16383 bytes) back to back into aligned buffers: each completes within 2 ms and is written completely; with 1024 bits and a length width of 12 the last write command of each transfer has the largest word count of the write master (gap G14) | S2-WR-01 |
| `test_long_packet` (TC-S2-14) | A packet of at least 64 KB and 16384 stream beats (at most the longest length) with gaps of the stream and backpressure of the memory | S2-WR-01, S2-ST-03 |
| `test_error_codes` (TC-S2-15) | SLVERR only, DECERR only, EXOKAY only, SLVERR before DECERR and DECERR before SLVERR within one packet, in two bursts on both sides of a 4 KB boundary (also where the buffer would fit into one burst): the result carries the slave error, the decode error, the slave error (interpretation I14), the slave error and the decode error | S2-RS-05 |
| `test_split` (TC-S2-17) | 40 packets of random lengths written over 1 to 5 buffers each, every buffer at a random address (every offset within a memory word) and of a random length, among them a packet that ends exactly at the end of a buffer, a packet whose last beat without valid bytes follows a buffer end, a packet without bytes and buffers of one byte; random gaps of the stream, 30 % stall and a latency of 20 cycles in the memory model: memory compared byte for byte with 16 unwritten bytes around every buffer; per buffer one result with its bytes, the start of packet on the first buffer of a packet (also of the packet without bytes, interpretation SGI-13) and the end of packet on its last | S2-SG-01, S2-SG-02, S2-ST-03, S2-RS-01 |
| `test_split_wait` (TC-S2-18) | A packet arrives without a command: `S_S2mm_Ready` stays '0' for 500 clock cycles, then the command takes it. A packet longer than the buffer of its command and no next command for 500 clock cycles: after the first buffer no stream beat is taken; the next command takes the rest | S2-SG-03, S2-ST-01 |
| `test_split_halt` (TC-S2-19) | `Run` falls one and a half chunks into the second buffer of a packet of three buffers, the next packet sent directly after it: the complete chunks are written, the result carries no end of packet, the rest of the packet, longer than 2**`LengthWidth_g` - 1 bytes where the length width allows, is discarded up to its `TLast`, the next packet waits at the input while halted and arrives complete after the restart with the start of packet. SLVERR on the first chunk of a buffer of four chunks of a packet of three buffers, the stream without gaps, the next packet directly after it: result with the error, the rest of the packet discarded through the discard segments of S2-1 (`FlushReq`), the next packet complete in the buffer of the next command. The same with a short rest and a write response latency of 200 cycles. A command accepted, `Run` falling in the next clock cycle, no packet: result with 0 bytes; after `Run` rises, a new packet longer than its buffer arrives complete and alone in the buffers of its two commands. `Run` falling while the split holds the first beat of a packet: the packet is discarded, the next one arrives complete. `Run` falling in the clock cycle after the `TLast` of a packet that ends one byte beyond its buffer: the buffer holds complete chunks or is full, without the end of packet, the last byte is discarded, and the next packet arrives complete and alone. `Drain` inside a multi-buffer packet: no further write, no result, `Stopped` rises | S2-SG-01, S2-SG-02, S2-HA-01, S2-HA-02, S2-RS-03 |
| `test_keyhole` (TC-S2-20) | Keyhole commands of packets of 1 byte, one memory word, 16 and 17 memory words and 3.5 bursts, at aligned and unaligned addresses, also next to a 4 KB boundary and at the top of the address space: every AW burst FIXED with at most 16 beats at the address with the bits below the memory width cleared; the address is the FIFO window of the memory model (PKG-12), so every beat lands in the next word of its backing range: the backing range holds the packet packed from lane 0, the strobes of the last beat only for the remaining bytes, and nothing else is written (write window); an incrementing transfer after a keyhole transfer and the reverse are both correct; in the `s_` configurations also a keyhole packet over two buffers | S2-SG-04, S2-IF-01 |
| `test_halt_sweep` (TC-S2-21) | A buffer of six chunks (more than the data buffer holds); packets of the buffer length less one byte, the buffer length, one byte more, one chunk less one byte, one chunk and one byte, one beat and two beats; for each, `Run` falls after the beat 4, 3, 2 or 1 beats before the last one and 0 to 6 clock cycles after the handshake of the `TLast`, once with an always ready memory and once with a memory that stalls 80 % of the cycles with a latency of 20 (the data buffer fills and the stream port stalls inside the long packets). After each halt: `Stopped` within 4000 clock cycles, then the restart at once. Checked every time, from what the channel took while `Run` was '1': a packet whose `TLast` was taken and that fits is complete with the end of packet; a packet longer than the buffer gives the overflow without the split; a cut packet gives complete chunks (with the split also the full buffer) without the end of packet; a packet that had not started is written completely by the next command; the next packet, queued behind it from the halt on, is complete, alone and has the start of packet; the start of packet only in a buffer with bytes or with the end of packet; the bytes in and around every buffer; while `Run` is '0' the stream port takes only the rest of a cut packet, at most up to its `TLast` and all of it when the `TLast` comes, and nothing of a packet that had not started or had ended (handshakes counted in the cycles with `Run` '1' and '0') | S2-HA-01, S2-HA-02, S2-HA-03 |
| `test_overlap` (TC-S2-22) | Write responses 300 clock cycles late: three packets of different lengths, each ending in its buffer, commanded back to back: the second command is accepted before the first result, the third only after it (one transfer ahead), the results in command order; with `Split_g` the same for a packet over three buffers, the start of packet only in the first result and the end only in the last; then 24 packets of random lengths (with `Split_g` over 1 to 3 buffers) with a random response latency of 0 to 150 clock cycles per packet and 50 % stall: every result in command order with its bytes, start and end of packet, the bytes in and around every buffer; then a drain while a result is queued, its responses 400 clock cycles late: `Stopped` only once every write is answered, no result | S2-RS-06, S2-IF-03, S2-SG-02, S2-HA-02 |
| `test_overlap_error` (TC-S2-23) | With `Split_g`: SLVERR on the last chunk of the first buffer of a packet of three buffers, buffers of 16 chunks and responses four chunk times late (each its beats and 6 clock cycles), so that the second buffer has written a third to a half of its chunks when the error arrives: the first result carries the error, the bench lowers `Run` 200 clock cycles after the response latency after it, the second result only after the halt, with the bytes written, no start and no end of packet and no error, fewer bytes than its buffer where it has several chunks, its bytes in memory beyond the failing buffer and nothing else written; no third command accepted; `Stopped` within 1000 clock cycles, the rest discarded; after the restart the next packet is complete with the start of packet. In every configuration: SLVERR on the last chunk of a packet that ends in its buffer, the next packet arriving at once, the halt 600 clock cycles after the error result: the next result only after the halt, complete chunks or the whole packet, the start of packet when it has bytes, never the end of packet. With several chunks per buffer: SLVERR on the first chunk, the next command presented after that response and before the result: it is accepted, with `Cmd_Ready`, only after the result; this step needs two chunks within the longest length of 2**`LengthWidth_g` - 1 bytes and does not run in `w1024_s8`, `s_w1024_s8`, `w1024_s1024`, `s_w1024_s1024` and `w128_s32`, where one chunk is more than half of it. With `Split_g`: a full buffer queued with its responses 400 clock cycles late and `Run` falling right after it is queued, SLVERR on its last chunk: `Stopped` stays '0' until its result and rises within 1000 clock cycles after it; after the restart the next packet is complete and alone | S2-RS-03, S2-RS-04, S2-RS-06, S2-HA-01, S2-HA-03 |
| `test_chunk_align` (TC-S2-24) | With `Split_g`: buffers at the offsets 0, the stream width, the memory word, half a burst, a burst less the stream width, 1 byte, the stream width less 1 byte and the memory word and 1 byte above a burst boundary, and at the stream width and 1 byte below a 4 KB boundary; at each offset a buffer of five chunks and 3 bytes, a buffer shorter than its first chunk, buffers of three chunks with a packet that ends inside the first chunk and with one that ends inside the second chunk (inside a stream word a short chunk where they are enabled), and a buffer and packet of three chunks exactly (a first chunk up to the burst boundary adds a chunk). For each: the AW bursts equal the bench model (the chunk plan of S2-ST-04 with the short chunks of the table in section 2, and the split of the write master at 4 KB and at B memory words); at a multiple of the burst size and at a multiple of the stream width that is not one of the memory word no INCR burst crosses a multiple of the burst size; the result and the bytes in and around the buffer. A packet over two buffers, the first at the stream width and the second 1 byte above a burst boundary: the bursts of each buffer by its own plan, both results and the bytes. A keyhole buffer of up to three chunks one memory word above a burst boundary: the FIXED bursts of chunks of `ChunkBeats` beats (a resized first chunk adds one), the backing range of the FIFO window | S2-ST-04, S2-ST-03, S2-WR-03 |
| `test_short_rule` (TC-S2-25) | `shortBeats` of `odma_s2mm_pkg` for every memory width, every stream width up to it and every burst length of the generic ranges (B limited by 4 KB), against the table of section 2 | S2-ST-04 |
| `test_result_stall` (TC-S2-26) | The receiver of the results holds `Res_Ready` low in runs of 1 to 32 clock cycles, 50 to 95 % of the time: 16 packets of one buffer, with `Split_g` of one to four buffers, commanded back to back, every result in order with its bytes, start and end of packet, every buffer in memory. `Res_Ready` low while a queued result waits and the next transfer ends (with `Split_g` the full first buffer of a packet of two): both results in order when it rises. `Drain` while a queued result and one behind it wait: neither is returned, also not when `Res_Ready` rises; the core reset recovers the channel. Results that are not queued, under the same random runs: six transfers with SLVERR on their first burst (the error code, no end of packet, the rest of the packet flushed) and six transfers halted before their packet (0 bytes, no end of packet), then a complete packet. A packet cut by a halt whose first burst answers SLVERR only after the cut, while the result of the packet before is held (write responses 300 clock cycles late): both results in order, the error code and no end of packet for the cut packet, no flush (the packet after the restart is complete), in the configurations whose longest buffer holds two chunks | S2-RS-03, S2-RS-04, S2-RS-06, S2-HA-01, S2-HA-02, S2-SG-02 |
| `test_chunk_full` (TC-S2-27) | 40 packets of one beat before any command: without `Split_g` they enter until the chunk buffer (32 descriptors) or the data buffer is full, then the stream waits for 500 clock cycles; with `Split_g` no beat enters (S2-SG-03). One command per packet, a buffer of two beats each: every packet once with its bytes and the end of packet, the bytes around each buffer unchanged, one result per packet. Without `Split_g` and with a data buffer of more than 40 beats: the packets before fill all but one descriptor of the chunk buffer, a longer packet the last one with its first chunk and waits open; `Run` falls: the stored packets and the rest of the open packet are discarded up to its `TLast`, no write, no result, `Stopped`, and the next packet after the restart is complete in its buffer | S2-ST-01, S2-HA-01, S2-HA-03, S2-SG-03 |
| `test_job_stage` (TC-S2-28) | A packet of two full chunks with a last beat without valid bytes and a packet of one chunk, both in the data buffer before their commands, commanded back to back: the write master takes the write commands of both chunks while the feeder still moves the first one, the job of the empty beat fills the stage of the feed jobs, the first transfer queues its result, and the next transfer takes its chunk when the stage has space again: both results in command order with their bytes and the end of packet, the bytes in and around both buffers. The same with `Run` falling when the second command is accepted, while the stage is full: the stored packet is written completely with the end of packet, then `Stopped`; after the restart the next packet is complete | S2-RS-06, S2-ST-02, S2-HA-01, S2-HA-03 |

### 3.1 Test cases of the status stream (phase c)

Configurations of phase c (`Split_g` and `Status_g` true): `t_w32_s32` and `t_w512_s256`, as the configurations
without `t_`. The harness gets a status source on `S_Sts_*` (an AXI4-Stream VVC of 32 bits with random gaps on
request) and a status receiver on `Sts_*` (ready on request, with random stalls) that logs the status packets
offered; a monitor fails on `S_Sts_Ready` or `Sts_Valid` '1' without `Status_g`. The tests of section 3 that run in
the `s_` configurations also run in the `t_` configurations: the stream input, the writes and the results are those
without the status stream.

| Test ID | Description | Requirements |
| --- | --- | --- |
| `test_status_stream` (TC-S2-29) | 30 status packets of 6 words with random gaps, `TKeep` random, the receiver with random stalls: offered in order with words 2 to 6 as APP0 to APP4; packets of 1 to 5 words: the missing APP words 0; packets of 7 to 9 words: words after the sixth not offered; status packets sent while `Run` is '0' are taken; without `Status_g` (all other configurations) `S_Sts_Ready` and `Sts_Valid` stay '0' | S2-SS-01, S2-SS-02, S2-SS-06 |
| `test_status_full` (TC-S2-30) | The receiver takes nothing: six status packets are taken (four in the status buffer, two in the width converter), then `S_Sts_Ready` stays '0' for 200 clock cycles; once the receiver takes them the seventh follows; all offered in order. Again with the fourth packet of eight words, whose first six words take the last entry of the buffer: its last two words are dropped while the buffer is full, two more packets still fit, the next waits | S2-SS-01, S2-SS-02 |
| `test_status_pairing` (TC-S2-31) | Data packets A (written, its status taken), B (cut by the fall of `Run` inside the packet), C (sent to the port after `Run` falls, waiting there) and their status packets: B's status packet before the start, after the start but before the first packet after the start, and in the next status packet; after `Run` rises the first status packet offered is the one sent for C, also when B's arrives later; two halts with a cut packet each and no written packet between them: both status packets dropped; a start without a cut packet drops nothing | S2-SS-03 |
| `test_status_reset` (TC-S2-32) | `Drain` rises with status packets in the buffer and one being received: `S_Sts_Ready` '0' and nothing offered while it lasts; after `Rst` nothing is offered, the counts are zero (a start after `Rst` drops nothing), the next status packet is offered | S2-SS-04 |
| `test_ecc` (TC-S2-13), configurations of phase c | Single and double errors injected into the status buffer (bit 3) in parity and in data mode: the events at bit 3 only, one per status packet with the error (also a dropped one), the APP words unchanged except APP0 bits 0 and 1 for a double error in data mode; a single and a double error in an entry that waits at the buffer output while the receiver takes nothing: no event while it waits, one when it is taken | S2-SS-05 |

## 4. Requirement coverage

| Requirement | Test cases |
| --- | --- |
| S2-IF-01 | TC-S2-04, TC-S2-20 |
| S2-IF-02 | TC-S2-01 |
| S2-IF-03 | TC-S2-07, TC-S2-22 |
| S2-ST-01 | TC-S2-07, TC-S2-11, TC-S2-18, TC-S2-27 |
| S2-ST-02 | TC-S2-03, TC-S2-28 |
| S2-ST-03 | TC-S2-01, TC-S2-05, TC-S2-14, TC-S2-17, TC-S2-24 |
| S2-ST-04 | TC-S2-06, TC-S2-24, TC-S2-25 |
| S2-WR-01 | TC-S2-01, TC-S2-02, TC-S2-05, TC-S2-14, TC-S2-16 |
| S2-WR-02 | TC-S2-01, TC-S2-02, TC-S2-08 |
| S2-WR-03 | TC-S2-04, TC-S2-24 |
| S2-WR-04 | TC-S2-10 |
| S2-WR-05 | TC-S2-06 |
| S2-WR-06 | TC-S2-10 |
| S2-WR-07 | TC-S2-04, TC-S2-06; the end check of every test case |
| S2-RS-01 | TC-S2-01, TC-S2-17 |
| S2-RS-02 | TC-S2-08 |
| S2-RS-03 | TC-S2-09, TC-S2-19, TC-S2-23, TC-S2-26 |
| S2-RS-05 | TC-S2-15 |
| S2-RS-04 | TC-S2-08, TC-S2-09, TC-S2-23, TC-S2-26 |
| S2-RS-06 | TC-S2-22, TC-S2-23, TC-S2-26, TC-S2-28 |
| S2-HA-01, S2-HA-03 | TC-S2-09, TC-S2-11, TC-S2-19, TC-S2-21, TC-S2-23, TC-S2-26, TC-S2-27, TC-S2-28 |
| S2-HA-02 | TC-S2-09, TC-S2-12, TC-S2-19, TC-S2-21, TC-S2-22, TC-S2-26 |
| S2-FT-01 | TC-S2-13 |
| S2-SG-01, S2-SG-02 | TC-S2-17, TC-S2-19, TC-S2-26 |
| S2-SG-03 | TC-S2-18, TC-S2-27 |
| S2-SG-04 | TC-S2-20 |

## 5. Negative tests

| Check or error path | Test |
| --- | --- |
| Packet longer than the buffer | TC-S2-08 |
| Write error responses SLVERR and DECERR | TC-S2-09 |
| The error code of each response type, EXOKAY, the first error of a packet deciding | TC-S2-15 |
| Halt, write error and drain inside a packet of several buffers | TC-S2-19 |
| Write error of a transfer whose result waits for its responses while the next transfer runs | TC-S2-23 |
| Buffer beyond the top of the address space, buffer length of 0 | TC-S2-10 |
| Halt and drain in the middle of a packet | TC-S2-11, TC-S2-12 |
| Drain during the flush of a failed packet | TC-S2-12 |
| Results held by their receiver, drained while they wait | TC-S2-26 |
| Results of write errors and halts held by their receiver; a write error that arrives after the discard of the cut packet | TC-S2-26 |
| A full chunk buffer: the stream waits, no packet lost or taken twice; a halt with the chunk buffer full and a packet open | TC-S2-27 |
| ECC single and double errors of every buffer | TC-S2-13 |
| Clock cycles without write data inside a burst (W monitor, at the end of every test case; a mutant with low-latency writes and a wider memory shows that it fires, verification report section 5) | every test case |
| Writes outside the buffer (write window of the memory model, in every test) | TC-S2-01, TC-S2-02, TC-S2-08, TC-S2-17, TC-S2-20 |

The recovery of the state machines from an illegal state (`when others`) cannot be reached through the ports; it is
reviewed in the code and listed in the coverage report.
