# odma_sg: Verification Report

## 1. Test results

Run on 2026-12-01 in the GHDL CI of the repository, GitHub Actions run 46774039700 on commit c336368 (its
`results.xml`), with GHDL 6.0.0 (mcode), VUnit 5.0.0.dev7, UVVM 2026.03.20 and Open Logic 4.8.0-ft.2:
`python run.py -p 4 --xunit-xml results.xml`, the tests of `odma_sg_tb`.

QuestaSim (Questa Pro Microchip Edition 2024.3, time resolution 1 fs) ran the tests of phases a and b in release 0.2.0
(commit ad726b1, Open Logic 4.7.0-ft.10), with code coverage and in the optimised run without it, and all of them
passed; the code coverage of the core is in `docs/coverage.md`. The tests of phase c run in QuestaSim with the release
that contains them.

| Testbench | Tests | Passed |
| --- | --- | --- |
| `odma_sg_tb` | 207 (23 test cases: 19 in all ten configurations, TC-SG-10 in the seven with both channels, TC-SG-22 and TC-SG-23 in the four `app` configurations, TC-SG-17 in `default` and `app`) | 207 |

Descriptor rate (TC-SG-17 in `default`, results returned at once, chains of 16 descriptors):

| Channels | Memory latency 0 | Memory latency 20 clock cycles |
| --- | --- | --- |
| One channel | 22 clock cycles per descriptor | 42 clock cycles per descriptor |
| Both channels, per channel | 40 clock cycles per descriptor | 80 clock cycles per descriptor |

With the window of two descriptors a channel fetches descriptor n + 2 after the result of n, so the rate is the time
of one fetch and its entry into the buffer; both channels share the read side of the descriptor port.

## 2. Summary

All test cases pass; every requirement of the specification is covered (see the verification plan and the compliance
matrix). VSG reports no errors and no warnings. The sources synthesise with `ghdl --synth` without errors and without
latches in the configurations of section 3; the only warnings are the RAM attributes of the Open Logic buffers that
GHDL does not handle.

Findings:

| Finding | Resolution |
| --- | --- |
| The counters of the window stopped the simulation with a range error right after a clock edge: the buffer output and the command handshake follow the edge one delta cycle after the registers, so one delta cycle combined the pop of the last cycle with the new count. At a clock edge the counts never leave 0 to 2 | The counters are modular 2-bit values and the queue of the issued commands is written without an index from a count, so no delta cycle produces an out-of-range value; no saturation logic |
| A fetch could start in the clock cycle between the arrival of a stale descriptor and its check at the head of the buffer | A fetched stale descriptor stops further fetch requests at once (`StaleHold`, architecture section 4.3); TC-SG-07 checks that nothing behind it is fetched |
| The cyclic test expected a status write for every command; at the halt that ends the ring, the S2MM model ends its transfer without data | Correct behaviour (interpretation SGI-10): the test expects every completed descriptor written |
| TC-SG-23 placed the tail at the descriptor with `RXEOF`, so no descriptor followed the packet: a fault that did not stop the engine at a receive length that does not match passed | The cases that do not match place the tail three descriptors after the packet; TC-SG-23 checks that at most the descriptor after the packet was issued and that `CURDESC` stays at the descriptor with `RXEOF` |
| The largest packet of TC-SG-23 (two full buffers) stayed below 2**(`LengthWidth_g` + 1), so a fault that let the count of the packet bytes wrap passed | A packet of three full buffers saturates the count; with a wrapping count its APP4 (the sum modulo 2**`LengthWidth_g`) would match |
| The logs of the user application fields were fields of the observation record of the harness, which the harness assigns every clock cycle: arrays of that size in the record made the simulations about 100 times slower | The logs are signals of their own, written once per command and per status packet |
| `Halted` was set in the clock cycle after a fetch ended, while its descriptor was written into the buffer but not yet at the buffer output; `CurPtr`, which `Halted` freezes, then held the next descriptor to fetch, so a restart from `CURDESC` skipped a descriptor that was never started. TC-SG-11 found it in the `app` configurations, where the fetch of 13 words ends after the last result; the window exists with 8 words as well | The halt also waits until the buffer is empty or its output valid (architecture section 4.7); TC-SG-11 passes in every configuration |
| The stale sweep of TC-SG-12 raised `Drain` 0 to 40 clock cycles after the fetch handshake; with 13 words the descriptor reaches the head later, so no drain time came after the event | The sweep runs to 50 clock cycles |
| TC-SG-06 and TC-SG-16 built S2MM packets of several buffers above 255 bytes in `app_rx_lw8`; APP4 carries at most 2**`LengthWidth_g` - 1 bytes, so these packets never match (SG-AP-04) and the engine reported `DMAIntErr`, as specified | With `UseRxLength_g` the tests keep every packet within 2**`LengthWidth_g` - 1 bytes |
| TC-SG-18 ran only with the generic defaults of the testbench, outside the six configurations: the test list of the VUnit configuration did not name it | The list names every test; TC-SG-18 runs in all six configurations. The VUnit configuration of every testbench checks that its lists of tests and configurations match the tests of the testbench, so that a test missing from a list stops the run |

## 3. Generic ranges

| Generic | Declared range | Simulated | Synthesised |
| --- | --- | --- | --- |
| `IncludeMm2s_g`, `IncludeS2mm_g` | boolean (at least one true in the core) | both true, MM2S only, S2MM only | both true, MM2S only, S2MM only |
| `AddrWidth_g` | 32 to 64 | 32, 40, 48, 64 | 32, 48, 64 |
| `LengthWidth_g` | 8 to 26 | 8, 14, 16, 20, 26 | 8, 14, 26 |
| `App_g` | boolean | false, true (the four `app` configurations) | false, true (in the core with `StsCntrlStrm_g`) |
| `UseRxLength_g` | boolean | false, true (`app_rx_aw64`, `app_rx_lw8`, `app_rx_s2mm`) | false, true (in the core with `UseRxLength_g`) |

## 4. Checks of the testbench

Each of the following faults, inserted into a copy of the RTL, fails at least one test case; the RTL of the repository
passes all of them:

| Fault | Failing test case |
| --- | --- |
| A window of three descriptors | TC-SG-04 |
| No pause at the tail | TC-SG-01 |
| A tail pointer write at idle does not restart the engine | TC-SG-03 |
| Fetching continues after a stale descriptor | TC-SG-07 |
| A stale descriptor is issued | TC-SG-07 |
| `Cmplt` set for a failed transfer | TC-SG-08 |
| S2MM status without `DMAIntErr` for a slave error | TC-SG-08 |
| `RXSOF` and `RXEOF` swapped | TC-SG-02 |
| A packet event for a failed transfer | TC-SG-06 |
| A result of 0 bytes taken as not started while the channel runs | TC-SG-02 |
| `CURDESC` not at the descriptor of the first error | TC-SG-08 |
| `Keyhole` not taken at the fetch | TC-SG-14 |
| The tail pauses the engine in cyclic mode | TC-SG-13 |
| The descriptor not started does not hold `CURDESC` | TC-SG-11 |
| Halted before the status writes are answered | TC-SG-11 |
| The end pulse of a fetch before its last word | TC-SG-01 |
| The decode error code for every failed access | TC-SG-09 |
| The slave error code for every failed descriptor fetch | TC-SG-18 |
| The slave error code for every failed status write | TC-SG-18 |
| The priorities of the arbiters swapped | TC-SG-10 |
| The status written to the `CONTROL` word | TC-SG-02 |
| MM2S descriptors fetched without the user application fields (8 words) | TC-SG-20 |
| APP0 to APP4 of the MM2S command 0 | TC-SG-20 |
| The S2MM status written without the user application fields (1 word) | TC-SG-21 |
| The user application fields of the last status packet written into a descriptor without `RXEOF` | TC-SG-21 |
| The bytes of a packet not restarted at `RXSOF` | TC-SG-21 |
| The status write of the descriptor with `RXEOF` does not wait for its status packet | TC-SG-22 |
| No check of the receive length | TC-SG-23 |
| `Cmplt` set at a receive length that does not match | TC-SG-23 |
| No stop of the engine at a receive length that does not match | TC-SG-23 |
| The bytes of a packet counted without saturation | TC-SG-23 |
| The halt without the fetched descriptor at the buffer output | TC-SG-11 |

One more fault, in a branch that withdrew a granted access when a drain came before the master had taken the
command, survived. It is not equivalent, but its window of about one clock cycle cannot be reached through the ports.
The branch is removed: an access granted before a drain completes (architecture section 5), so the RTL has no
surviving fault of this list.

One fault passes and is equivalent: a drain ignored while the engine waits for a status packet (`Claim_s`). During a
drain `Sts_Ready` and the status write request are '0' in every state, and every drain ends with the reset of the
engine (the soft reset of the core), so the state that the engine reaches during a drain is never observed.

The recovery branches of the state machines (`when others`) cannot be reached through the ports.
