# Changelog

The notable changes of OpenDMA. The versions follow semantic versioning: 0.y.z while the core is at TRL 3, a major
version for an incompatible change of ports, generics or the register map, a minor version for a feature and a patch
version for a fix.

## [0.3.0] - 2026-12-02

Phase c: the control and status streams with the user application fields, the check of the receive length and the micro
DMA configuration. Technology readiness level 3 for Direct Register Mode, Scatter/Gather Mode and phase c.

### Added

- Control and status streams (phase c, `StsCntrlStrm_g` in Scatter/Gather Mode): the descriptor engine reads APP0 to
  APP4 of MM2S descriptors and sends them with the flag word 0xA0000000 as one control packet per packet
  (`M_Cntrl_*`, `Cntrl_RstOut`); the status packets of the stream peer (`S_Sts_*`, `Sts_RstOut`) go into APP0 to
  APP4 of the S2MM descriptor with `RXEOF`, 0 into the other descriptors (PG021 Tables 32, 39 and 40).
- The check of the receive length of the status stream (`UseRxLength_g`): `DMAIntErr` and a halt when APP4 does not
  match the bytes of the packet (PG021 Table 17, bit 4).
- The micro DMA configuration (`MicroDma_g`), served by the full data path: every transfer of the micro mode is a
  transfer of the normal configuration.
- FT buffer indices 10 (control buffer) and 11 (status buffer) in the extension window.

### Changed

- `StsCntrlStrm_g`, `UseRxLength_g` and `MicroDma_g` are accepted in every combination with the other generics; the
  streams exist in Scatter/Gather Mode only, and `EXT_CONFIG` reads the functions the core contains.
- With `UseRxLength_g` every packet of the S2MM stream is shorter than 2**`LengthWidth_g` bytes, the longest receive
  length of APP4 (user guide, section 5.7).

### Fixed

- `CURDESC` after a halt in which the last fetch of a channel ends after the last transfer and its status write: the
  engine now waits until the fetched descriptor is at the output of its buffer (issue #45, the same change as release
  0.2.2).

### Verification

- The full GHDL regression of 1324 tests (CI) and the full QuestaSim regression with code coverage on 36e4e22
  (3 h 6 min) pass. Code coverage (merged over all tests): statements 1304 of 1305, branches 729 of 731, conditions 350
  of 371, expressions 171 of 191; every remaining miss is justified in `docs/coverage.md`. The tests of phases a and b
  also run with the functions of phase c; the mutation checks of phase c fail a test for 40 of 41 faults (one is
  equivalent).

## [0.2.2] - 2026-12-02

A fix of the Scatter/Gather engine. No port, generic or register changes. Technology readiness level 3 for Direct
Register Mode and Scatter/Gather Mode, unchanged.

### Fixed

- `CURDESC` after a halt: when the last fetch of a channel ended while `RS` was 0 and after the last transfer and its
  status write, the engine reported halted before the fetched descriptor reached the output of its buffer, and
  `CURDESC` held the next descriptor instead of the fetched one. A restart from `CURDESC` without a soft reset then
  skipped a descriptor that was never started. The halt now waits until the fetched descriptor is at the buffer
  output (`odma_sg`, architecture section 4.7). Affected: 0.1.0 to 0.2.1. A soft reset before the restart, as the
  drivers do, avoids it. TC-SG-11 halts in this window in every configuration of `odma_sg_tb`.

### Verification

- The full GHDL regression of 1048 tests in the CI of the release pull request (run 46774135321) and the full QuestaSim
  regression with code coverage on d045c72 pass. Code coverage (merged over all tests): statements 1190 of 1190,
  branches 676 of 677, conditions 327 of 349, expressions 124 of 144; the misses are those of 0.2.0 and keep their
  justification in `docs/coverage.md`.

## [0.2.1] - 2026-11-18

Open Logic 4.8.0-ft.2. No port, generic, register or behaviour of OpenDMA changes. Technology readiness level 3 for
Direct Register Mode and Scatter/Gather Mode, unchanged.

### Changed

- Open Logic 4.8.0-ft.2 (1f4a6c3), based on Open Logic 4.8.0 (from 4.7.0-ft.10). Of the 25 Open Logic files that
  OpenDMA compiles, only `olo_axi_master_full` differs, inside the entity: the width of its beat count and the byte
  offset of an address are computed in a form that differs from 4.7.0-ft.10 for 8-bit AXI data only. At the memory
  widths of OpenDMA (32 to 1024 bits) the entity behaves as before.
- Documentation: the hardware test with the drivers of a processor system (phase d) and TRL 4 are part of a
  reference system of the family.

### Fixed

- Documentation build: the heading hook accepts the additional argument of the table of contents extension of
  Markdown 3.11.3, and the build pins Markdown 3.11.3.

### Verification

- The sources and testbenches of OpenDMA are those of 0.2.0. The release evidence is the full GHDL regression of the
  release head in the CI of the release pull request. QuestaSim does not run again: the QuestaSim results and the
  code coverage of 0.2.0 (ad726b1) stand, as no source or testbench of OpenDMA changed and the only changed Open
  Logic file behaves as before at the memory widths of OpenDMA.

## [0.2.0] - 2026-10-23

Throughput: the MM2S read bursts in flight as a generic, the rates over the memory latency in the user guide, and
Open Logic 4.7.0-ft.10. Technology readiness level 3 for Direct Register Mode and Scatter/Gather Mode, unchanged.

### Added

- `Mm2sReadBursts_g` (2 to 8, default 6): the MM2S read bursts in flight, an OpenDMA extension outside the
  PG021 parameters. With the defaults MM2S sends one stream beat per clock cycle up to a memory read latency of 72
  clock cycles; 2, the behaviour of 0.1.0, reaches 8. The internal read FIFO of the read master grows with the value.

### Changed

- Open Logic 4.7.0-ft.10 (from 4.7.0-ft.8); no port, generic or register of OpenDMA changes. Its write master
  overlaps consecutive commands, so S2MM with a memory wider than the stream is faster with short chunks: for
  example 0.98 instead of 0.70 beats per clock cycle with 512 / 256 bits and 8-beat bursts (user guide section 7).

### Fixed

- Verification: the test end fails on a missing or an extra expected alert, whatever the stop limits of the test. It
  compares the alert counters of every level from WARNING to TB_FAILURE with the expected alerts and ends the
  simulation with a failure. Before, a test that had raised the TB_ERROR stop limit passed when an expected TB_ERROR
  alert did not occur: TC-PKG-10 is the only such test, and its alert occurs.
- `docs/coverage.md` of 0.1.0 gave a wrong reason for rows 265 and 305 of `odma_s2mm_write`: both are reachable and
  are now tested (TC-S2-28). The behaviour was correct.
- User guide section 7 of 0.1.0 named one waiting S2MM result as the cause of the pause at an S2MM buffer boundary
  in Scatter/Gather Mode; the cause is the window of two descriptors per channel of the engine. Section 7 now also
  gives the rates over the read latency and over the write response latency.

## [0.1.0] - 2026-10-20

First release: Direct Register Mode and Scatter/Gather Mode of a DMA core between AXI4 memory and AXI4-Stream
peripherals with the register map, descriptor format and programming sequences of the AMD AXI DMA (PG021,
version 7.1). Technology readiness level 3 for this scope: fully verified by simulation, not yet tested on hardware.

### Features

- `odma_core` with an MM2S and an S2MM channel, each optional, the AXI4-Lite register port, the interrupt outputs and
  the reset outputs of the stream peers.
- Direct Register Mode: the register map and fields, the programming sequences of both channels, halt, soft reset,
  interrupts and their enables, the DMA errors from the response codes of the memory.
- Scatter/Gather Mode: descriptor engine with one descriptor port for both channels, tail pointer mode, cyclic mode,
  interrupt coalescing with threshold and delay timer, the errors of the engine, packets of one or several
  descriptors in both channels.
- Transfers at any byte address and of any length up to 2**`LengthWidth_g` - 1 bytes, memory widths 32 to 1024 bits,
  stream widths 8 to 1024 bits, bursts split at 4 KB and at the burst size.
- Keyhole transfers with FIXED bursts.
- S2MM throughput: the next buffer is accepted while the write responses of the one before arrive; in
  Scatter/Gather Mode the chunks follow the buffer address; low-latency write commands with equal memory and stream
  widths.
- Every buffer is a fault-tolerant Open Logic entity with SECDED ECC; error counters, status, interrupt and error
  injection in the extension register window (0x100 to 0x1FF).
- Vendor-independent VHDL-2008 on Open Logic 4.7.0-ft.8 (open-space-hdl/open-logic-ft); a register header for C
  (`sw/odma_regs.h`).

### Verification

- 1009 tests in six testbenches pass in GHDL 6.0.0 and in QuestaSim 2024.3 (time resolution 1 fs), with code
  coverage and in the optimised run without it.
- Code coverage: every statement, 675 of 676 branches; every remaining miss of branches, state machines,
  conditions and expressions is justified in `docs/coverage.md`.
- GHDL synthesis of the core in 23 configurations; 8 inconsistent configurations are rejected by the
  configuration check.

### Not included

- Control and status streams with the user application fields, the receive length in the status stream and micro
  DMA (phase c).
- Multichannel mode and the asynchronous clock configuration (not in scope).
