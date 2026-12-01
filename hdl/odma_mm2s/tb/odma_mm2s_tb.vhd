---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- VUnit testbench of odma_mm2s: the test cases TC-MM-01 to TC-MM-23 of the verification plan.
-- Expected stream data is read from the memory model, never taken from the DUT.
--
-- Documentation: hdl/odma_mm2s/docs/verification_plan.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;
    use ieee.math_real.all;

library vunit_lib;
    context vunit_lib.vunit_context;

library uvvm_util;
    context uvvm_util.uvvm_util_context;

library work;
    use work.odma_tb_pkg.all;
    use work.odma_tb_mem_pkg.all;
    use work.odma_tb_memvar_pkg.all;
    use work.odma_mm2s_tb_pkg.all;
    use work.odma_mm2s_tb_pktvar_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity odma_mm2s_tb is
    generic (
        runner_cfg    : string;
        AddrWidth_g   : positive := 32;
        LengthWidth_g : positive := 26;
        MemWidth_g    : positive := 32;
        StreamWidth_g : positive := 32;
        BurstBeats_g  : positive := 16;
        BufferBeats_g : positive := 64;
        ReadBursts_g  : positive := 6;
        Join_g        : boolean  := false;
        Control_g     : boolean  := false
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture sim of odma_mm2s_tb is

    subtype Addr_t is unsigned(63 downto 0);

    constant StreamBytes_c : positive := StreamWidth_g / 8;
    constant MemBytes_c    : positive := MemWidth_g / 8;
    constant BurstBytes_c  : positive := BurstBeats_g * MemBytes_c;
    constant MaxLen_c      : positive := 2**LengthWidth_g - 1;
    -- Stream beats of one burst; MM-RD-05 applies from 8 on
    constant BurstStream_c : positive := BurstBeats_g * MemBytes_c / StreamBytes_c;
    -- Clock cycles without a new burst after which the buffers are full (TC-MM-06): more than the time the
    -- stream side needs for a burst
    constant Quiet_c       : positive := 4 * BurstStream_c + 1000;

    -- Read latencies of the memory model for the logged rates of TC-MM-05
    type Latencies_t is array (0 to 2) of natural;

    constant RdLatencies_c : Latencies_t := (20, 50, 100);

    -- Longest FIXED burst: 16 beats, at most the bursts of the read master (MM-SG-03)
    constant FixedBeats_c : positive := minimum(16, minimum(BurstBeats_g, 4096 / MemBytes_c));

    -- Expected results of TC-MM-16, checked while the commands are sent
    constant MaxCmds_c : positive := 32;

    type CmdNat_a is array (0 to MaxCmds_c - 1) of natural;

    -- APP0 to APP4 of the control packets expected (phase c)
    type App_a is array (0 to 63) of std_logic_vector(159 downto 0);

    -- Flag word of a control packet (interpretation I15)
    constant Flag_c : std_logic_vector(31 downto 0) := x"A0000000";

    -- Error codes of a result
    constant ErrNone_c : std_logic_vector(1 downto 0) := "00";
    constant ErrInt_c  : std_logic_vector(1 downto 0) := "01";
    constant ErrSlv_c  : std_logic_vector(1 downto 0) := "10";
    constant ErrDec_c  : std_logic_vector(1 downto 0) := "11";

    -- Region k of 64 KB of the memory
    function region (k : natural) return Addr_t is
    begin
        return to_unsigned(k * 65536, 64);
    end function;

    -- APP0 to APP4 of command n: words that differ per command and per word
    function appOf (n : natural) return std_logic_vector is
        variable A_v : std_logic_vector(159 downto 0);
    begin

        for i in 0 to 4 loop
            A_v(32 * i + 31 downto 32 * i) := std_logic_vector(to_unsigned(n mod 65536, 16)) &
                                              std_logic_vector(to_unsigned((16 * n + i) mod 65536, 16)) xor
                                              x"A55A3CC3";
        end loop;

        return A_v;
    end function;

    -- Highest byte address of the address space
    function topAddr return Addr_t is
        variable A_v : Addr_t := (others => '0');
    begin
        A_v(AddrWidth_g - 1 downto 0) := (others => '1');
        return A_v;
    end function;

    -- Memory words that contain the bytes from addr to addr + len - 1
    function words (
        addr : Addr_t;
        len  : positive) return natural is
    begin
        return to_integer((addr + len - 1) / MemBytes_c) - to_integer(addr / MemBytes_c) + 1;
    end function;

    signal Clk          : std_logic;
    signal Cmd_Valid    : std_logic                      := '0';
    signal Cmd_Ready    : std_logic;
    signal Cmd_Addr     : std_logic_vector(63 downto 0)  := (others => '0');
    signal Cmd_Length   : natural                        := 0;
    signal Cmd_Sof      : std_logic                      := '1';
    signal Cmd_Eof      : std_logic                      := '1';
    signal Cmd_Keyhole  : std_logic                      := '0';
    signal Cmd_App      : std_logic_vector(159 downto 0) := (others => '0');
    signal RstIn        : std_logic                      := '0';
    signal FixedAddr    : std_logic_vector(63 downto 0)  := (others => '0');
    signal Res_Ready    : std_logic                      := '1';
    signal ChRun        : std_logic                      := '0';
    signal ChDrain      : std_logic                      := '0';
    signal Stopped      : std_logic;
    signal Ready        : ReadyCfg_r                     := ReadyAlways_c;
    signal CntrlReady   : ReadyCfg_r                     := ReadyAlways_c;
    signal CntrlLog     : Cntrl_a;
    signal StreamClear  : std_logic                      := '0';
    signal EccInjValid  : std_logic_vector(3 downto 0)   := "0000";
    signal EccInjDouble : std_logic                      := '0';
    signal EccInjData   : std_logic                      := '0';
    signal Obs          : Obs_r;

begin

    test_runner_watchdog(runner, 200 ms);

    i_th : entity work.odma_mm2s_th
        generic map (
            AddrWidth_g   => AddrWidth_g,
            LengthWidth_g => LengthWidth_g,
            MemWidth_g    => MemWidth_g,
            StreamWidth_g => StreamWidth_g,
            BurstBeats_g  => BurstBeats_g,
            BufferBeats_g => BufferBeats_g,
            ReadBursts_g  => ReadBursts_g,
            Join_g        => Join_g,
            Control_g     => Control_g
        )
        port map (
            Clk          => Clk,
            Cmd_Valid    => Cmd_Valid,
            Cmd_Ready    => Cmd_Ready,
            Cmd_Addr     => Cmd_Addr,
            Cmd_Length   => Cmd_Length,
            Cmd_Sof      => Cmd_Sof,
            Cmd_Eof      => Cmd_Eof,
            Cmd_Keyhole  => Cmd_Keyhole,
            Cmd_App      => Cmd_App,
            Res_Ready    => Res_Ready,
            Run          => ChRun,
            Drain        => ChDrain,
            RstIn        => RstIn,
            Stopped      => Stopped,
            Ready        => Ready,
            CntrlReady   => CntrlReady,
            StreamClear  => StreamClear,
            FixedAddr    => FixedAddr,
            EccInjValid  => EccInjValid,
            EccInjDouble => EccInjDouble,
            EccInjData   => EccInjData,
            CntrlLog     => CntrlLog,
            Obs          => Obs
        );

    p_control : process is
        variable Addr_v     : Addr_t;
        variable Len_v      : natural;
        variable Len2_v     : natural;
        variable Res_v      : natural;
        variable Cnt_v      : natural;
        variable Cnt2_v     : natural;
        variable Expected_v : natural  := 0;       -- Packets expected so far
        variable Sec_v      : Nat4_a;
        variable Ded_v      : Nat4_a;
        variable C0_v       : natural;
        variable NCntrl_v   : natural;
        variable ExpApp_v   : App_a;
        variable Sof_v      : std_logic;
        variable Pkt_v      : std_logic_vector(191 downto 0);
        variable Seed1_v    : positive := 3;
        variable Seed2_v    : positive := 77;
        variable Rand_v     : real;
        variable N_v        : natural;
        variable Checked_v  : natural;
        variable Sent_v     : natural;
        variable Win_v      : Addr_t;
        variable Back_v     : Addr_t;
        variable Err_v      : std_logic_vector(1 downto 0);
        variable Eof_v      : std_logic;
        variable ExpLen_v   : CmdNat_a;
        variable ExpEof_v   : std_logic_vector(0 to MaxCmds_c - 1);

        procedure cycles (n : natural) is
        begin

            for i in 1 to n loop
                wait until rising_edge(Clk);
            end loop;

        end procedure;

        -- One transfer command, after its handshake
        procedure sendCmd (
            addr    : Addr_t;
            len     : natural;
            eof     : std_logic                      := '1';
            keyhole : std_logic                      := '0';
            sof     : std_logic                      := '1';
            app     : std_logic_vector(159 downto 0) := (others => '0')) is
        begin
            Cmd_Addr    <= std_logic_vector(addr);
            Cmd_Length  <= len;
            Cmd_Eof     <= eof;
            Cmd_Keyhole <= keyhole;
            Cmd_Sof     <= sof;
            Cmd_App     <= app;
            Cmd_Valid   <= '1';
            odmaWaitHighAtEdge(Clk, Cmd_Ready, 1 ms, "command accepted");
            Cmd_Valid   <= '0';
            Cmd_Keyhole <= '0';
            Cmd_Sof     <= '1';
        end procedure;

        -- n control packets after the first one c0, with the expected APP words of ExpApp_v from index 0 (MM-CS-02)
        procedure checkCntrl (
            c0  : natural;
            n   : natural;
            msg : string) is
        begin
            if Obs.CntrlCount < c0 + n then
                wait until Obs.CntrlCount >= c0 + n for 2 ms;
            end if;
            check_value(Obs.CntrlCount - c0, n, ERROR, msg & ": control packets");

            for j in 0 to minimum(n, Obs.CntrlCount - c0) - 1 loop
                Pkt_v := CntrlLog((c0 + j) mod MaxCntrl_c);
                check_value(Pkt_v(31 downto 0), Flag_c, ERROR, msg & ": flag word of control packet " & to_string(j));
                check_value(Pkt_v(191 downto 32), ExpApp_v(j), ERROR, msg & ": APP0 to APP4 of control packet " &
                            to_string(j));
            end loop;

            check_value(Obs.CntrlErr, 0, ERROR, msg & ": TKeep and TLast of the control stream");
        end procedure;

        -- The stream checker expects the bytes of the memory from addr as one buffer of a packet; last: the
        -- packet ends with this buffer
        procedure expect (
            addr : Addr_t;
            len  : positive;
            last : boolean := true) is
        begin
            Pkts_v.push(addr, len, last);
            if last then
                Expected_v := Expected_v + 1;
            end if;
        end procedure;

        -- Random natural from lo to hi
        procedure rnd (
            lo  : natural;
            hi  : natural;
            res : out natural) is
            variable R_v : real;
        begin
            uniform(Seed1_v, Seed2_v, R_v);
            res := lo + integer(floor(R_v * real(hi - lo + 1))) mod (hi - lo + 1);
        end procedure;

        -- All expected packets received
        procedure streamDone is
        begin
            if Obs.Packets < Expected_v then
                wait until Obs.Packets >= Expected_v for 20 ms;
            end if;
            check_value(Obs.Packets, Expected_v, ERROR, "packets on the stream");
        end procedure;

        procedure waitRes (n : natural) is
        begin
            if Obs.ResCount < n then
                wait until Obs.ResCount >= n for 20 ms;
            end if;
            check_value(Obs.ResCount, n, ERROR, "results");
        end procedure;

        procedure checkRes (
            i     : natural;
            bytes : natural;
            eof   : std_logic;
            err   : std_logic_vector(1 downto 0);
            msg   : string) is
        begin
            check_value(Obs.Results(i mod MaxResults_c).Bytes, bytes, ERROR, msg & ": result bytes");
            check_value(Obs.Results(i mod MaxResults_c).Eof, eof, ERROR, msg & ": result end of packet");
            check_value(Obs.Results(i mod MaxResults_c).Err, err, ERROR, msg & ": result error code");
        end procedure;

        -- A transfer checked on the stream and its result
        procedure transfer (
            addr : Addr_t;
            len  : positive;
            msg  : string) is
            constant Res_c : natural := Obs.ResCount;
        begin
            expect(addr, len);
            sendCmd(addr, len);
            streamDone;
            waitRes(Res_c + 1);
            checkRes(Res_c, len, '1', ErrNone_c, msg);
        end procedure;

        -- Checks the results that have arrived against the expected lengths and ends of packet
        procedure checkResults is
        begin

            while Checked_v < Obs.ResCount - Res_v loop
                checkRes(Res_v + Checked_v, ExpLen_v(Checked_v mod MaxCmds_c), ExpEof_v(Checked_v mod MaxCmds_c),
                         ErrNone_c, "command " & to_string(Checked_v));
                Checked_v := Checked_v + 1;
            end loop;

        end procedure;

        -- Restarts the stream counters of the harness
        procedure clearStream is
        begin
            StreamClear <= not StreamClear;
            wait until rising_edge(Clk);
            wait until rising_edge(Clk);
        end procedure;

    -- Comment for the style checker: subprograms above, statements below
    begin
        test_runner_setup(runner, runner_cfg);
        disable_log_msg(ALL_MESSAGES);
        enable_log_msg(ID_LOG_HDR);
        enable_log_msg(ID_SEQUENCER);
        -- Every burst is checked against the burst limit of the configuration and 4 KB
        Mem_v.setMaxBeats(0, BurstBeats_g);
        wait for 20 * ClkPeriod_c;
        wait until rising_edge(Clk);
        ChRun <= '1';

        while test_suite loop

            if run("test_aligned") then
                log(ID_LOG_HDR, "TC-MM-01 transfers at aligned addresses");
                Mem_v.fill(0, region(1), 65536, 5);

                for i in 0 to 4 loop
                    Len_v := 1 when i = 0 else
                             StreamBytes_c when i = 1 else
                             MemBytes_c when i = 2 else
                             BurstBytes_c when i = 3 else
                             7 * BurstBytes_c / 2;
                    Len_v := minimum(minimum(Len_v, MaxLen_c), 16384);
                    transfer(region(1) + i * 4096, Len_v, "aligned transfer of " & to_string(Len_v) & " bytes");
                end loop;

                -- A transfer without the end of packet continues the packet of the next one
                Len_v  := 4 * StreamBytes_c;
                Len2_v := minimum(2 * StreamBytes_c + 1, MaxLen_c);
                Res_v  := Obs.ResCount;
                expect(region(1) + 32768, Len_v + Len2_v);
                sendCmd(region(1) + 32768, Len_v, '0');
                sendCmd(region(1) + 32768 + Len_v, Len2_v, '1');
                streamDone;
                waitRes(Res_v + 2);
                checkRes(Res_v, Len_v, '0', ErrNone_c, "transfer without the end of packet");
                checkRes(Res_v + 1, Len2_v, '1', ErrNone_c, "transfer with the end of packet");

            elsif run("test_unaligned") then
                log(ID_LOG_HDR, "TC-MM-02 every start offset, reads of the words of the buffer only");
                Mem_v.fill(0, region(1), 65536, 9);

                for ofs in 0 to MemBytes_c - 1 loop

                    for i in 0 to 4 loop
                        Len_v  := 1 when i = 0 else
                                  maximum(MemBytes_c - 1, 1) when i = 1 else
                                  MemBytes_c when i = 2 else
                                  MemBytes_c + 1 when i = 3 else
                                  3 * MemBytes_c;
                        Len_v  := minimum(Len_v, MaxLen_c);
                        Addr_v := region(1) + 4 * MemBytes_c * (ofs mod 8) + ofs;
                        Mem_v.clearStats(0);
                        transfer(Addr_v, Len_v, "offset " & to_string(ofs) & ", " & to_string(Len_v) & " bytes");
                        check_value(Mem_v.beatsRead(0), words(Addr_v, Len_v), ERROR, "memory words read");
                    end loop;

                end loop;

            elsif run("test_bursts") then
                log(ID_LOG_HDR, "TC-MM-03 4 KB boundaries and the burst limit");
                Mem_v.fill(0, region(1), 65536, 11);
                Len_v := minimum(3 * 4096 + 100, MaxLen_c);
                transfer(region(1) + 8192 - 3, Len_v, "transfer across 4 KB boundaries");
                Len_v := minimum(5 * BurstBytes_c + 3, minimum(MaxLen_c, 40000));
                transfer(region(1) + 4096 - minimum(BurstBytes_c, 4096) + 1, Len_v, "transfer of several bursts");
                check_value(Obs.ArBadAttr, 0, ERROR, "ArSize, ArBurst, ArLock, ArCache and ArProt");

            elsif run("test_backpressure") then
                log(ID_LOG_HDR, "TC-MM-04 backpressure of the stream peer and of the memory");
                Mem_v.fill(0, region(1), 65536, 13);
                Mem_v.setStall(0, 50);
                Mem_v.setLatency(0, 30);
                Ready.Percent <= 50;

                for i in 1 to 20 loop
                    uniform(Seed1_v, Seed2_v, Rand_v);
                    Len_v  := 1 + integer(trunc(Rand_v * real(minimum(MaxLen_c, 2000) - 1)));
                    uniform(Seed1_v, Seed2_v, Rand_v);
                    Addr_v := region(1) + integer(trunc(Rand_v * 60000.0));
                    transfer(Addr_v, Len_v, "random transfer " & to_string(i));
                end loop;

            elsif run("test_throughput") then
                log(ID_LOG_HDR, "TC-MM-05 one stream beat per clock cycle");
                Len_v  := minimum(MaxLen_c, 64 * BurstBytes_c);
                Mem_v.fill(0, region(1), Len_v, 15);
                clearStream;
                transfer(region(1), Len_v, "transfer of 64 bursts");
                Cnt_v  := (Len_v + StreamBytes_c - 1) / StreamBytes_c;
                Cnt2_v := Obs.LastBeat - Obs.FirstBeat + 1;
                log(ID_SEQUENCER, "throughput: " & to_string(Cnt_v) & " beats in " & to_string(Cnt2_v) &
                    " clock cycles, " & to_string(BurstStream_c) & " stream beats per burst");
                -- MM-RD-05 applies with at least 8 stream beats per burst
                if BurstStream_c >= 8 then
                    check_value(Cnt2_v <= Cnt_v + 2, ERROR, "clock cycles from the first to the last of " &
                                to_string(Cnt_v) & " beats: " & to_string(Cnt2_v));
                end if;

                -- The same transfer with a read latency in the memory model: the rates are logged and listed in
                -- the verification report
                for k in RdLatencies_c'range loop
                    Mem_v.setLatency(0, RdLatencies_c(k));
                    clearStream;
                    transfer(region(1), Len_v, "transfer of 64 bursts, read latency " &
                             to_string(RdLatencies_c(k)));
                    Cnt2_v := Obs.LastBeat - Obs.FirstBeat + 1;
                    log(ID_SEQUENCER, "throughput at read latency " & to_string(RdLatencies_c(k)) & ": " &
                        to_string(Cnt_v) & " beats in " & to_string(Cnt2_v) & " clock cycles");
                    -- MM-RD-07: one beat per clock cycle up to a read latency of (ReadBursts_g - 1) x the stream
                    -- beats of a burst - 8, with at least 8 stream beats per burst
                    if BurstStream_c >= 8 and RdLatencies_c(k) <= (ReadBursts_g - 1) * BurstStream_c - 8 then
                        check_value(Cnt2_v <= Cnt_v + 2, ERROR, "clock cycles from the first to the last of " &
                                    to_string(Cnt_v) & " beats at read latency " & to_string(RdLatencies_c(k)) &
                                    ": " & to_string(Cnt2_v));
                    end if;
                end loop;

                Mem_v.setLatency(0, 0);

            elsif run("test_bus_not_held") then
                log(ID_LOG_HDR, "TC-MM-06 a stopped stream peer never holds the R channel");
                Len_v      := minimum(MaxLen_c, 65536);
                Mem_v.fill(0, region(1), Len_v, 17);
                clearStream;
                expect(region(1), Len_v);
                sendCmd(region(1), Len_v);
                odmaWaitAtLeast(Obs.Beats, 10, 1 ms, "stream beats before the stall");
                Ready.Hold <= '1';
                Cnt_v      := Obs.RHeld;
                -- Wait until no further burst comes for Quiet_c clock cycles, then for twice as long
                Cnt2_v := Obs.ArCount;

                for i in 1 to 100 loop
                    cycles(Quiet_c);
                    exit when Obs.ArCount = Cnt2_v;
                    Cnt2_v := Obs.ArCount;
                end loop;

                cycles(2 * Quiet_c);
                check_value(Obs.ArCount, Cnt2_v, ERROR, "no further read burst while the buffers are full");
                check_value(Obs.RHeld, Cnt_v, ERROR, "R channel held while the stream peer stops");
                -- The bursts issued fit into the buffers: the read data buffer, the internal FIFO of the master
                -- (ReadBursts_g bursts) and the register stages (a few words)
                check_value(Cnt2_v <= (Obs.Bytes + (BufferBeats_g + 4) * StreamBytes_c + ReadBursts_g * BurstBytes_c +
                                       4 * MemBytes_c) / BurstBytes_c + 2,
                            ERROR, "read bursts bounded by the buffers: " & to_string(Cnt2_v));
                Ready.Hold <= '0';
                streamDone;
                waitRes(1);
                checkRes(0, Len_v, '1', ErrNone_c, "transfer after the stop");

            elsif run("test_queue") then
                log(ID_LOG_HDR, "TC-MM-07 commands back to back, a rejected one between two good ones");
                Mem_v.fill(0, region(1), 65536, 19);
                Len_v := minimum(3 * MemBytes_c + 5, MaxLen_c);
                expect(region(1) + 3, Len_v);
                expect(region(1) + 20000, Len_v);
                sendCmd(region(1) + 3, Len_v);
                sendCmd(topAddr - 3, 8);
                sendCmd(region(1) + 20000, Len_v);
                streamDone;
                waitRes(3);
                checkRes(0, Len_v, '1', ErrNone_c, "first transfer");
                checkRes(1, 0, '1', ErrDec_c, "rejected transfer");
                checkRes(2, Len_v, '1', ErrNone_c, "third transfer");

            elsif run("test_result_timing") then
                log(ID_LOG_HDR, "TC-MM-08 the result follows the handshake of the last beat");
                Mem_v.fill(0, region(1), 65536, 21);
                Len_v := minimum(4 * StreamBytes_c + 1, MaxLen_c);
                -- The stream peer takes the last beat 40 clock cycles late
                Ready <= (Percent => 100, Hold => '0', StallBeat => (Len_v - 1) / StreamBytes_c, StallCycles => 40);
                clearStream;
                transfer(region(1), Len_v, "delayed last beat");
                check_value(Obs.LastBeat - Obs.FirstBeat >= 40, ERROR, "last beat delayed");
                check_value(Obs.Results(0).Cycle > Obs.LastBeat, ERROR, "result after the last beat");

            elsif run("test_read_errors") then
                log(ID_LOG_HDR, "TC-MM-09 error responses of the memory");
                Mem_v.fill(0, region(1), 65536, 23);
                Len_v := minimum(4 * MemBytes_c, MaxLen_c);

                for i in 0 to 2 loop
                    Addr_v := region(1) + i * 4096;
                    Mem_v.clearErrors(0);
                    if i = 0 then
                        Mem_v.setError(0, 0, Addr_v + Len_v / 2, Addr_v + Len_v / 2, ErrSlv_c, TbDirRead);
                    elsif i = 1 then
                        Mem_v.setError(0, 0, Addr_v + Len_v - 1, Addr_v + Len_v - 1, ErrDec_c, TbDirRead);
                    else
                        Mem_v.setError(0, 0, Addr_v, Addr_v, ErrSlv_c, TbDirRead);
                        Mem_v.setError(0, 1, Addr_v + Len_v - 1, Addr_v + Len_v - 1, ErrDec_c, TbDirRead);
                    end if;
                    -- The transfer is sent completely, the result has an error code
                    expect(Addr_v, Len_v);
                    sendCmd(Addr_v, Len_v);
                    streamDone;
                    waitRes(i + 1);
                    check_value(Obs.Results(i).Bytes, Len_v, ERROR, "result bytes");
                    check_value(Obs.Results(i).Err = ErrSlv_c or Obs.Results(i).Err = ErrDec_c, ERROR,
                                "result with an error code");
                end loop;

                -- A transfer after a failed one has no error
                Mem_v.clearErrors(0);
                transfer(region(1) + 4 * 4096, Len_v, "transfer after the failed ones");

            elsif run("test_beyond_top") then
                log(ID_LOG_HDR, "TC-MM-10 the top of the address space, a command of length 0");
                Len_v := minimum(100, MaxLen_c);
                Mem_v.fill(0, topAddr - Len_v + 1, Len_v, 25);
                transfer(topAddr - Len_v + 1, Len_v, "buffer ending at the top of the address space");
                -- One byte beyond the top: no burst, no beat
                Cnt_v := Obs.ArCount;
                clearStream;
                sendCmd(topAddr - Len_v + 2, Len_v);
                waitRes(2);
                checkRes(1, 0, '1', ErrDec_c, "buffer beyond the top");
                -- Length 0: no burst, no beat
                sendCmd(region(1), 0);
                waitRes(3);
                checkRes(2, 0, '1', ErrInt_c, "command of length 0");
                cycles(20);
                check_value(Obs.ArCount, Cnt_v, ERROR, "no read burst");
                check_value(Obs.Beats, 0, ERROR, "no stream beat");

                -- Drain of the entries of these commands, which have no read: popped without a result. A: both at the
                -- head of the transfer buffer while their result is held, a transfer behind them whose read is still
                -- outstanding (read latency 200 clock cycles)
                Mem_v.fill(0, region(2), 65536, 26);
                clearStream;
                Res_v     := Obs.ResCount;
                Cnt_v     := Obs.ArCount;
                Res_Ready <= '0';
                sendCmd(topAddr - Len_v + 2, Len_v);
                sendCmd(region(2), 0);
                Cnt2_v    := Obs.ResHeld;
                cycles(20);
                check_value(Obs.ResHeld - Cnt2_v >= 10, true, ERROR,
                            "drain A: the result of the entry at the head is held");
                check_value(Obs.ArCount, Cnt_v, ERROR, "drain A: no read burst for the error entries");
                Mem_v.setLatency(0, 200);
                sendCmd(region(2), Len_v);
                if Obs.ArCount = Cnt_v then
                    odmaWaitAtLeast(Obs.ArCount, Cnt_v + 1, 1 ms, "drain A: read of the transfer behind");
                end if;
                cycles(20);
                check_value(Obs.RLastCount, Cnt_v, ERROR, "drain A: the read of the transfer behind is outstanding");
                ChDrain   <= '1';
                Res_Ready <= '1';
                if Stopped = '0' then
                    odmaWaitHigh(Stopped, 1 ms, "drain A: Stopped");
                end if;
                cycles(20);
                check_value(Obs.ResCount, Res_v, ERROR, "drain A: no result of a drained entry");
                check_value(Obs.Beats, 0, ERROR, "drain A: no stream beat");
                check_value(Obs.RLastCount, Obs.ArCount, ERROR, "drain A: every read burst completed");
                Mem_v.setLatency(0, 0);
                RstIn   <= '1';
                cycles(2);
                RstIn   <= '0';
                ChDrain <= '0';
                cycles(2);
                transfer(region(2) + 4096, Len_v, "transfer after drain A");

                -- B: the same entries reach the head during the drain, behind a transfer whose packet was sent and
                -- whose result is held
                clearStream;
                Res_v     := Obs.ResCount;
                Res_Ready <= '0';
                expect(region(2) + 8192, Len_v);
                sendCmd(region(2) + 8192, Len_v);
                streamDone;
                Cnt2_v    := Obs.ResHeld;
                cycles(20);
                check_value(Obs.ResHeld - Cnt2_v >= 10, true, ERROR, "drain B: the result of the transfer is held");
                Cnt_v     := Obs.ArCount;
                sendCmd(topAddr - Len_v + 2, Len_v);
                sendCmd(region(2), 0);
                cycles(20);
                check_value(Obs.ArCount, Cnt_v, ERROR, "drain B: no read burst for the error entries");
                ChDrain   <= '1';
                Res_Ready <= '1';
                if Stopped = '0' then
                    odmaWaitHigh(Stopped, 1 ms, "drain B: Stopped");
                end if;
                cycles(20);
                check_value(Obs.ResCount, Res_v, ERROR, "drain B: no result of a drained entry");
                check_value(Obs.ArCount, Cnt_v, ERROR, "drain B: no read burst during the drain");
                RstIn   <= '1';
                cycles(2);
                RstIn   <= '0';
                ChDrain <= '0';
                cycles(2);
                transfer(region(2) + 12288, Len_v, "transfer after drain B");

            elsif run("test_halt") then
                log(ID_LOG_HDR, "TC-MM-11 halt during a transfer");
                Mem_v.fill(0, region(1), 65536, 27);
                Ready.Percent <= 50;
                Len_v         := minimum(16 * BurstBytes_c, minimum(MaxLen_c, 16384));
                expect(region(1), Len_v);
                sendCmd(region(1), Len_v);
                ChRun         <= '0';
                Cnt_v         := 0;

                loop
                    wait until rising_edge(Clk);
                    -- Obs shows the results up to the clock edge before
                    exit when Obs.ResCount > 0;
                    if Stopped = '1' then
                        Cnt_v := Cnt_v + 1;
                    end if;
                end loop;

                check_value(Cnt_v, 0, ERROR, "clock cycles with Stopped before the result");
                streamDone;
                checkRes(0, Len_v, '1', ErrNone_c, "transfer completed after the halt");
                cycles(3);
                check_value(Stopped, '1', ERROR, "Stopped after the result");
                -- A command is not accepted while halted
                Cnt_v      := Obs.ArCount;
                Cmd_Addr   <= std_logic_vector(region(1));
                Cmd_Length <= 16;
                Cmd_Valid  <= '1';

                for i in 1 to 100 loop
                    wait until rising_edge(Clk);
                    check_value(Cmd_Ready, '0', ERROR, "no command accepted while halted");
                end loop;

                Cmd_Valid <= '0';
                check_value(Obs.ArCount, Cnt_v, ERROR, "no read while halted");

            elsif run("test_drain") then
                log(ID_LOG_HDR, "TC-MM-12 drain during a transfer with a stalled stream peer");
                Len_v      := minimum(MaxLen_c, 65536);
                Mem_v.fill(0, region(1), Len_v, 29);
                clearStream;
                expect(region(1), Len_v);
                sendCmd(region(1), Len_v);
                odmaWaitAtLeast(Obs.Beats, 10, 1 ms, "stream beats before the stall");
                Ready.Hold <= '1';
                cycles(20);
                Cnt_v      := Obs.Beats;
                ChDrain    <= '1';
                cycles(2);
                -- The stream peer is ready again, the channel sends nothing
                Ready.Hold <= '0';
                odmaWaitHigh(Stopped, 1 ms, "Stopped after the drain");
                cycles(20);
                check_value(Obs.Beats, Cnt_v, ERROR, "no stream beat during the drain");
                check_value(Obs.RLastCount, Obs.ArCount, ERROR, "every read burst completed");
                check_value(Obs.ResCount, 0, ERROR, "no result of the drained transfer");
                -- No command is accepted during a drain
                Cmd_Valid <= '1';

                for i in 1 to 100 loop
                    wait until rising_edge(Clk);
                    check_value(Cmd_Ready, '0', ERROR, "no command accepted during the drain");
                end loop;

                Cmd_Valid <= '0';

                -- Rst of the core during a packet (it also resets the memory model): the stream output stops at once,
                -- no result, and the next transfer is correct
                RstIn   <= '1';
                cycles(2);
                RstIn   <= '0';
                ChDrain <= '0';
                cycles(2);
                Res_v   := Obs.ResCount;
                Mem_v.fill(0, region(2), Len_v, 31);
                clearStream;
                expect(region(2), Len_v);
                sendCmd(region(2), Len_v);
                odmaWaitAtLeast(Obs.Beats, 10, 1 ms, "stream beats before the reset");
                wait until rising_edge(Clk);
                RstIn   <= '1';
                cycles(2);
                Cnt_v   := Obs.Beats;
                RstIn   <= '0';
                cycles(50);
                check_value(Obs.Beats, Cnt_v, ERROR, "no stream beat after the reset");
                check_value(Obs.ResCount, Res_v, ERROR, "no result of the transfer cut by the reset");
                -- The drained and the cut packet never end
                Expected_v := Obs.Packets;
                clearStream;
                transfer(region(3), minimum(3 * StreamBytes_c, MaxLen_c), "packet after the reset during a packet");

            elsif run("test_ecc") then
                log(ID_LOG_HDR, "TC-MM-13 single and double errors injected into the three buffers");
                -- d = 0: single error, d = 1: double error (parity bits), d = 2: single error on a data bit, which
                -- only a channel that uses the corrected output of the buffer passes
                Mem_v.fill(0, region(1), 65536, 31);
                Len_v         := minimum(2 * StreamBytes_c, MaxLen_c);
                Len2_v        := minimum(3 * StreamBytes_c + 1, MaxLen_c);
                Ready.Percent <= 30;

                for b in 0 to 3 loop

                    -- The control buffer (b = 3) with Control_g only, with a double error in data mode (d = 3) as well
                    for d in 0 to 3 loop
                        next when (b = 3 and not Control_g) or (d = 3 and b /= 3);
                        C0_v  := Obs.CntrlCount;
                        Sec_v := Obs.EccSec;
                        Ded_v := Obs.EccDed;
                        Res_v := Obs.ResCount;
                        -- A first transfer waits at the stalled stream peer with its data, entry and response
                        Ready.Hold <= '1';
                        Addr_v     := region(1) + (3 * b + d) * 1024;
                        expect(Addr_v, Len_v);
                        sendCmd(Addr_v, Len_v);
                        cycles(200);
                        -- The error goes into the next word written to the buffer: the data, the entry or the
                        -- response of the second transfer, which then waits at the output of the buffer while the
                        -- first transfer completes
                        wait until rising_edge(Clk);
                        EccInjDouble   <= '1' when d = 1 or d = 3 else '0';
                        EccInjData     <= '1' when d >= 2 else '0';
                        EccInjValid    <= (others => '0');
                        EccInjValid(b) <= '1';
                        wait until rising_edge(Clk);
                        EccInjValid    <= (others => '0');
                        expect(Addr_v + 512, Len2_v);
                        sendCmd(Addr_v + 512, Len2_v, app => appOf(4 * b + d));
                        cycles(200);
                        Ready.Hold     <= '0';
                        streamDone;
                        waitRes(Res_v + 2);
                        checkRes(Res_v, Len_v, '1', ErrNone_c, "first transfer, buffer " & to_string(b));
                        checkRes(Res_v + 1, Len2_v, '1', ErrNone_c, "second transfer, buffer " & to_string(b));
                        cycles(4);

                        -- The control packet of the second transfer: a double error in data mode flips bits 0 and 1 of APP0
                        -- (MM-CS-06)
                        if Control_g then
                            ExpApp_v(0) := (others => '0');
                            ExpApp_v(1) := appOf(4 * b + d);
                            if b = 3 and d = 3 then
                                ExpApp_v(1)(1 downto 0) := not ExpApp_v(1)(1 downto 0);
                            end if;
                            checkCntrl(C0_v, 2, "buffer " & to_string(b) & ", case " & to_string(d));
                        end if;

                        for i in 0 to 3 loop
                            Cnt_v  := 1 when i = b and (d = 0 or d = 2) else 0;
                            Cnt2_v := 1 when i = b and (d = 1 or d = 3) else 0;
                            check_value(Obs.EccSec(i) - Sec_v(i), Cnt_v, ERROR, "Ecc_Sec of buffer " & to_string(i));
                            check_value(Obs.EccDed(i) - Ded_v(i), Cnt2_v, ERROR, "Ecc_Ded of buffer " & to_string(i));
                        end loop;

                    end loop;

                end loop;

            elsif run("test_error_codes") then
                log(ID_LOG_HDR, "TC-MM-15 error codes of the read responses");
                Mem_v.fill(0, region(1), 65536, 31);
                Len_v := minimum(4 * MemBytes_c, MaxLen_c);
                Res_v := Obs.ResCount;

                -- SLVERR, DECERR, EXOKAY in the middle; SLVERR first and DECERR last; DECERR first and SLVERR last
                for i in 0 to 4 loop
                    Addr_v := region(1) + i * 4096;
                    Mem_v.clearErrors(0);

                    case i is
                        when 0 =>
                            Mem_v.setError(0, 0, Addr_v + Len_v / 2, Addr_v + Len_v / 2, ErrSlv_c, TbDirRead);
                            Err_v := ErrSlv_c;
                        when 1 =>
                            Mem_v.setError(0, 0, Addr_v + Len_v / 2, Addr_v + Len_v / 2, ErrDec_c, TbDirRead);
                            Err_v := ErrDec_c;
                        when 2 =>
                            -- EXOKAY: the slave error, not the internal error code (interpretation I14)
                            Mem_v.setError(0, 0, Addr_v + Len_v / 2, Addr_v + Len_v / 2, "01", TbDirRead);
                            Err_v := ErrSlv_c;
                        when 3 =>
                            Mem_v.setError(0, 0, Addr_v, Addr_v, ErrSlv_c, TbDirRead);
                            Mem_v.setError(0, 1, Addr_v + Len_v - 1, Addr_v + Len_v - 1, ErrDec_c, TbDirRead);
                            Err_v := ErrSlv_c;
                        when others =>
                            Mem_v.setError(0, 0, Addr_v, Addr_v, ErrDec_c, TbDirRead);
                            Mem_v.setError(0, 1, Addr_v + Len_v - 1, Addr_v + Len_v - 1, ErrSlv_c, TbDirRead);
                            Err_v := ErrDec_c;
                    end case;

                    expect(Addr_v, Len_v);
                    sendCmd(Addr_v, Len_v);
                    streamDone;
                    waitRes(Res_v + i + 1);
                    checkRes(Res_v + i, Len_v, '1', Err_v, "error case " & to_string(i));
                end loop;

                Mem_v.clearErrors(0);
                transfer(region(1) + 5 * 4096, Len_v, "transfer after the failed ones");

            elsif run("test_join") then
                log(ID_LOG_HDR, "TC-MM-16 packets of several commands");
                Mem_v.fill(0, region(1), 65536, 33);
                Ready.Percent <= 50;
                Mem_v.setStall(0, 30);
                Mem_v.setLatency(0, 20);
                Res_v         := Obs.ResCount;
                Checked_v     := 0;
                Sent_v        := 0;

                for p in 0 to 39 loop
                    rnd(1, 5, N_v);

                    for k in 0 to N_v - 1 loop
                        -- 1 byte and one stream beat first, then random lengths that end on any lane
                        if p = 0 and k = 0 then
                            Len_v := 1;
                        elsif p = 1 and k = 0 then
                            Len_v := StreamBytes_c;
                        else
                            rnd(1, minimum(minimum(3 * BurstBytes_c, 4096), MaxLen_c), Len_v);
                        end if;
                        rnd(0, 65536 - Len_v, Len2_v);
                        Addr_v                         := region(1) + Len2_v;
                        Eof_v                          := '1' when k = N_v - 1 else '0';
                        expect(Addr_v, Len_v, k = N_v - 1);
                        ExpLen_v(Sent_v mod MaxCmds_c) := Len_v;
                        ExpEof_v(Sent_v mod MaxCmds_c) := Eof_v;
                        sendCmd(Addr_v, Len_v, Eof_v);
                        Sent_v                         := Sent_v + 1;
                        checkResults;
                    end loop;

                end loop;

                streamDone;
                waitRes(Res_v + Sent_v);
                checkResults;
                Ready.Percent <= 100;
                Mem_v.setStall(0, 0);
                Mem_v.setLatency(0, 0);

            elsif run("test_join_results") then
                log(ID_LOG_HDR, "TC-MM-17 results of the commands of a packet");
                Mem_v.fill(0, region(1), 65536, 35);
                Len_v  := maximum(1, StreamBytes_c / 2);
                Len2_v := minimum(4 * StreamBytes_c, MaxLen_c);
                Res_v  := Obs.ResCount;
                clearStream;
                -- The stream peer holds TReady low before beat 1 for 200 clock cycles
                Ready.StallBeat   <= 1;
                Ready.StallCycles <= 200;
                expect(region(1), Len_v, false);
                expect(region(1) + 4096, Len2_v, true);
                sendCmd(region(1), Len_v, '0');
                sendCmd(region(1) + 4096, Len2_v, '1');
                waitRes(Res_v + 1);
                check_value(Obs.Beats <= 1, ERROR, "first result while the stream peer holds the packet");
                checkRes(Res_v, Len_v, '0', ErrNone_c, "command without the end of packet");
                cycles(20);
                check_value(Obs.ResCount, Res_v + 1, ERROR, "no result of the second command before TLast");
                streamDone;
                waitRes(Res_v + 2);
                checkRes(Res_v + 1, Len2_v, '1', ErrNone_c, "command with the end of packet");
                check_value(Obs.Results((Res_v + 1) mod MaxResults_c).Cycle > Obs.LastBeat, ERROR,
                            "result after the beat with TLast");
                Ready.StallBeat   <= -1;

            elsif run("test_join_halt") then
                log(ID_LOG_HDR, "TC-MM-18 a packet left open by a halt, an error or a drain");
                Mem_v.fill(0, region(1), 65536, 39);

                -- Halt after the first command of a packet; the join holds 1, B - 1 or B bytes at the end
                for c in 0 to 2 loop
                    next when c = 1 and StreamBytes_c = 1;
                    Len_v      := 2 * StreamBytes_c + 1 when c = 0 else
                                  3 * StreamBytes_c - 1 when c = 1 else
                                  2 * StreamBytes_c;
                    Len_v      := minimum(Len_v, MaxLen_c);
                    Res_v      := Obs.ResCount;
                    Ready.Hold <= '1';
                    expect(region(1) + c * 4096, Len_v, true);
                    sendCmd(region(1) + c * 4096, Len_v, '0');
                    ChRun      <= '0';
                    cycles(40);
                    check_value(Stopped, '0', ERROR, "not stopped while the stream peer holds the open packet");
                    Ready.Hold <= '0';
                    odmaWaitHigh(Stopped, 1 ms, "Stopped after the TLast of the open packet");
                    cycles(1);
                    check_value(Obs.Packets, Expected_v, ERROR, "the packet ended with TLast before Stopped");
                    waitRes(Res_v + 1);
                    checkRes(Res_v, Len_v, '0', ErrNone_c, "command before the halt");
                    ChRun      <= '1';
                    transfer(region(1) + 8 * 4096, minimum(3 * StreamBytes_c, MaxLen_c), "packet after the halt");
                end loop;

                -- A read error on the first command, then the fall of Run (the engine halts after an error)
                Len_v := minimum(4 * MemBytes_c, MaxLen_c);
                Res_v := Obs.ResCount;
                Mem_v.setError(0, 0, region(1) + 12 * 4096, region(1) + 12 * 4096, ErrSlv_c, TbDirRead);
                expect(region(1) + 12 * 4096, Len_v, true);
                sendCmd(region(1) + 12 * 4096, Len_v, '0');
                ChRun <= '0';
                streamDone;
                odmaWaitHigh(Stopped, 1 ms, "Stopped after the command with the read error");
                waitRes(Res_v + 1);
                checkRes(Res_v, Len_v, '0', ErrSlv_c, "command with the read error");
                Mem_v.clearErrors(0);
                ChRun <= '1';
                transfer(region(1) + 9 * 4096, minimum(3 * StreamBytes_c, MaxLen_c), "packet after the error");

                -- Drain with a packet open: no further beat, Stopped, then the core reset
                Ready.Hold <= '1';
                clearStream;
                sendCmd(region(1) + 13 * 4096, minimum(4 * StreamBytes_c, MaxLen_c), '0');
                cycles(20);
                ChDrain    <= '1';
                cycles(2);
                Ready.Hold <= '0';
                odmaWaitHigh(Stopped, 1 ms, "Stopped after the drain");
                cycles(20);
                check_value(Obs.Beats, 0, ERROR, "no beat of the drained packet");
                RstIn      <= '1';
                cycles(2);
                RstIn      <= '0';
                ChDrain    <= '0';
                cycles(2);
                transfer(region(1) + 10 * 4096, minimum(3 * StreamBytes_c, MaxLen_c), "packet after the reset");

                -- Drain while the closing beat of a packet left open by a halt waits for the stream peer. The command
                -- of 2 x B + 1 bytes gives two full beats, the join holds its last byte for the closing beat; the peer
                -- stalls before that beat. The closing beat is not sent, Stopped, then the core reset
                Len_v             := minimum(2 * StreamBytes_c + 1, MaxLen_c);
                clearStream;
                Ready.StallBeat   <= 2;
                Ready.StallCycles <= 300;
                expect(region(1) + 14 * 4096, Len_v, true);
                sendCmd(region(1) + 14 * 4096, Len_v, '0');
                ChRun             <= '0';
                odmaWaitAtLeast(Obs.Beats, 2, 1 ms, "the beats before the closing beat");
                cycles(40);
                check_value(Obs.Beats, 2, ERROR, "the closing beat waits for the stream peer");
                check_value(Stopped, '0', ERROR, "not stopped while the closing beat waits");
                ChDrain           <= '1';
                odmaWaitHigh(Stopped, 1 ms, "Stopped after the drain of the closing beat");
                cycles(20);
                check_value(Obs.Beats, 2, ERROR, "no closing beat after the drain");
                Ready.StallBeat   <= -1;
                RstIn             <= '1';
                cycles(2);
                RstIn             <= '0';
                ChDrain           <= '0';
                ChRun             <= '1';
                cycles(2);
                -- The drained packets never end
                Expected_v := Obs.Packets;
                clearStream;
                transfer(region(1) + 11 * 4096, minimum(3 * StreamBytes_c, MaxLen_c),
                         "packet after the drain of the closing beat");

                -- Halt and drain in the same clock cycle (a soft reset of the core) while a packet is open between
                -- two of its commands: the peer has taken the two full beats of the first command, the join holds its
                -- last byte. No closing beat, Stopped, then the core reset
                clearStream;
                expect(region(1) + 15 * 4096, Len_v, true);
                sendCmd(region(1) + 15 * 4096, Len_v, '0');
                odmaWaitAtLeast(Obs.Beats, 2, 1 ms, "the full beats of the first command");
                cycles(40);
                check_value(Stopped, '0', ERROR, "not stopped while the packet is open");
                wait until rising_edge(Clk);
                ChRun      <= '0';
                ChDrain    <= '1';
                odmaWaitHigh(Stopped, 1 ms, "Stopped after the halt and the drain of an open packet");
                cycles(20);
                check_value(Obs.Beats, 2, ERROR, "no closing beat after the halt and the drain");
                RstIn      <= '1';
                cycles(2);
                RstIn      <= '0';
                ChDrain    <= '0';
                ChRun      <= '1';
                cycles(2);
                Expected_v := Obs.Packets;
                clearStream;
                transfer(region(1) + 12 * 4096, minimum(3 * StreamBytes_c, MaxLen_c),
                         "packet after the halt and the drain");

            elsif run("test_join_halt_sweep") then
                log(ID_LOG_HDR, "TC-MM-20 halt at every clock cycle after the second command of a packet is accepted");
                Mem_v.fill(0, region(1), 65536, 43);
                Len_v  := minimum(2 * StreamBytes_c + 1, MaxLen_c);
                Len2_v := minimum(StreamBytes_c + 3, MaxLen_c);

                for e in 0 to 1 loop

                    for d in 0 to 8 loop
                        -- The first command of a packet has passed the stream (its result is returned, the join holds
                        -- its last byte); the second, with (e = 1) or without the end of packet, is accepted and Run
                        -- falls d clock cycles after its handshake, before or after its entry reaches the stream
                        Eof_v := '1' when e = 1 else '0';
                        Res_v := Obs.ResCount;
                        clearStream;
                        expect(region(1) + 2 * 4096, Len_v, false);
                        expect(region(1) + 3 * 4096 + 1, Len2_v, true);
                        sendCmd(region(1) + 2 * 4096, Len_v, '0');
                        waitRes(Res_v + 1);
                        sendCmd(region(1) + 3 * 4096 + 1, Len2_v, Eof_v);
                        cycles(d);
                        ChRun <= '0';
                        -- Both commands complete; the packet ends with TLast on the last byte of the second (its end of
                        -- packet or the closing beat after the halt); one result each, no further command
                        streamDone;
                        waitRes(Res_v + 2);
                        checkRes(Res_v, Len_v, '0', ErrNone_c, "first command, halt after " & to_string(d));
                        checkRes(Res_v + 1, Len2_v, Eof_v, ErrNone_c, "second command, halt after " & to_string(d));
                        if Stopped = '0' then
                            odmaWaitHigh(Stopped, 1 ms, "Stopped after the halt after " & to_string(d));
                        end if;
                        check_value(Stopped, '1', ERROR, "Stopped after the halt after " & to_string(d));
                        cycles(50);
                        check_value(Obs.ResCount, Res_v + 2, ERROR, "no further result, halt after " & to_string(d));
                        check_value(Obs.Packets, Expected_v, ERROR, "one packet, halt after " & to_string(d));
                        -- Run again: a fresh packet is complete
                        ChRun <= '1';
                        transfer(region(1) + 5 * 4096, minimum(3 * StreamBytes_c, MaxLen_c),
                                 "packet after the halt after " & to_string(d));
                    end loop;

                end loop;

            elsif run("test_keyhole") then
                log(ID_LOG_HDR, "TC-MM-19 keyhole reads with FIXED bursts");
                -- The window of the memory model returns the words of its backing range in order (PKG-12)
                Mem_v.fill(0, region(2), 65536, 41);

                for i in 0 to 5 loop
                    Len_v := 1 when i = 0 else
                             MemBytes_c when i = 1 else
                             16 * MemBytes_c when i = 2 else
                             17 * MemBytes_c when i = 3 else
                             7 * BurstBytes_c / 2;
                    Len_v := minimum(minimum(Len_v, MaxLen_c), 16384);

                    for ofs in 0 to 1 loop
                        -- The window: the last memory word of a 4 KB page, at an unaligned address for ofs 1; the
                        -- last case the top of the address space
                        if i = 5 then
                            Win_v := topAddr - MemBytes_c + 1;
                        else
                            Win_v := region(1) + (2 * i + ofs + 1) * 4096 - MemBytes_c;
                        end if;
                        if ofs = 1 then
                            Win_v := Win_v + MemBytes_c / 2;
                        end if;
                        Back_v    := region(2) + (2 * i + ofs) * 4096;
                        Mem_v.setFifo(0, Win_v, Back_v);
                        FixedAddr <= std_logic_vector(Win_v - (Win_v mod MemBytes_c));
                        Cnt_v     := Obs.ArFixed;
                        Res_v     := Obs.ResCount;
                        expect(Back_v, Len_v);
                        sendCmd(Win_v, Len_v, '1', '1');
                        streamDone;
                        waitRes(Res_v + 1);
                        checkRes(Res_v, Len_v, '1', ErrNone_c, "keyhole read of " & to_string(Len_v) & " bytes");
                        N_v       := (Len_v + MemBytes_c - 1) / MemBytes_c;
                        check_value(Obs.ArFixed - Cnt_v, (N_v + FixedBeats_c - 1) / FixedBeats_c, ERROR,
                                    "FIXED bursts of the keyhole read");
                        check_value(Obs.ArFixLong, 0, ERROR, "no FIXED burst longer than 16 beats");
                        check_value(Obs.ArFixAddr, 0, ERROR, "every FIXED burst at the window word");
                        -- An incrementing read after the keyhole read
                        Cnt_v := Obs.ArFixed;
                        transfer(region(2) + 32768, minimum(3 * MemBytes_c, MaxLen_c), "incrementing read after it");
                        check_value(Obs.ArFixed, Cnt_v, ERROR, "no FIXED burst of an incrementing read");
                    end loop;

                end loop;

            elsif run("test_control") then
                log(ID_LOG_HDR, "TC-MM-21 control packets of the commands with the start of packet");
                Mem_v.fill(0, region(1), 65536, 41);
                Ready.Percent      <= 60;
                CntrlReady.Percent <= 40;
                Res_v              := Obs.ResCount;
                C0_v               := Obs.CntrlCount;
                NCntrl_v           := 0;
                Sent_v             := 0;
                Checked_v          := 0;

                for p in 0 to 39 loop
                    -- With Join_g packets of one to three commands, the start of packet on the first; without Join_g
                    -- every command is a packet, with a random start of packet
                    N_v := 1;
                    if Join_g then
                        rnd(1, 3, N_v);
                    end if;

                    for c in 0 to N_v - 1 loop
                        rnd(1, minimum(minimum(3 * BurstBytes_c, MaxLen_c), 1500), Len_v);
                        rnd(0, 65536 - Len_v, Len2_v);
                        Addr_v                         := region(1) + Len2_v;
                        rnd(0, 1, Cnt2_v);
                        Sof_v                          := '1' when (Join_g and c = 0) or (not Join_g and Cnt2_v = 1) else '0';
                        Eof_v                          := '1' when c = N_v - 1 else '0';
                        expect(Addr_v, Len_v, Eof_v = '1');
                        sendCmd(Addr_v, Len_v, Eof_v, '0', Sof_v, appOf(Sent_v));
                        ExpLen_v(Sent_v mod MaxCmds_c) := Len_v;
                        ExpEof_v(Sent_v mod MaxCmds_c) := Eof_v;
                        if Sof_v = '1' then
                            ExpApp_v(NCntrl_v) := appOf(Sent_v);
                            NCntrl_v           := NCntrl_v + 1;
                        end if;
                        Sent_v := Sent_v + 1;
                        checkResults;
                    end loop;

                end loop;

                streamDone;
                waitRes(Res_v + Sent_v);
                checkResults;
                if Control_g then
                    checkCntrl(C0_v, NCntrl_v, "control packets of 40 packets");
                else
                    -- Without the control stream no control beat (MM-CS-07, the harness alerts on TValid)
                    check_value(Obs.CntrlCount, C0_v, ERROR, "no control packet without Control_g");
                end if;

            elsif run("test_control_full") then
                log(ID_LOG_HDR, "TC-MM-22 a full control buffer stops the commands with the start of packet only");
                Mem_v.fill(0, region(1), 65536, 43);
                Len_v           := minimum(2 * BurstBytes_c, MaxLen_c);
                Res_v           := Obs.ResCount;
                C0_v            := Obs.CntrlCount;
                CntrlReady.Hold <= '1';

                -- Five packets with the start of packet (four in the control buffer, one in the width converter): data
                -- and results do not wait for the control stream
                for k in 0 to 4 loop
                    ExpApp_v(k) := appOf(100 + k);
                    expect(region(1) + k * 4096, Len_v);
                    sendCmd(region(1) + k * 4096, Len_v, app => appOf(100 + k));
                end loop;

                streamDone;
                waitRes(Res_v + 5);
                cycles(100);
                check_value(Obs.CntrlCount, C0_v, ERROR, "no control packet while the sink holds TReady low");
                -- The sixth command with the start of packet is not accepted
                Cmd_Addr   <= std_logic_vector(region(1) + 6 * 4096);
                Cmd_Length <= Len_v;
                Cmd_Eof    <= '1';
                Cmd_Sof    <= '1';
                Cmd_App    <= appOf(106);
                Cmd_Valid  <= '1';

                for i in 1 to 1000 loop
                    wait until rising_edge(Clk);
                    check_value(Cmd_Ready, '0', ERROR, "a command with the start of packet waits for the control buffer");
                end loop;

                Cmd_Valid <= '0';
                wait until rising_edge(Clk);
                -- A command without the start of packet passes
                expect(region(1) + 5 * 4096, Len_v);
                sendCmd(region(1) + 5 * 4096, Len_v, sof => '0', app => appOf(105));
                streamDone;
                waitRes(Res_v + 6);
                -- The sixth command is accepted once the sink takes a control packet
                expect(region(1) + 6 * 4096, Len_v);
                Cmd_Addr        <= std_logic_vector(region(1) + 6 * 4096);
                Cmd_Length      <= Len_v;
                Cmd_Sof         <= '1';
                Cmd_App         <= appOf(106);
                Cmd_Valid       <= '1';
                CntrlReady.Hold <= '0';
                odmaWaitHighAtEdge(Clk, Cmd_Ready, 1 ms, "sixth command with the start of packet accepted");
                check_value(Obs.CntrlCount > C0_v, true, ERROR, "a control packet left before the sixth command");
                Cmd_Valid       <= '0';
                streamDone;
                waitRes(Res_v + 7);
                ExpApp_v(5)     := appOf(106);
                checkCntrl(C0_v, 6, "control packets of the six commands with the start of packet");

            elsif run("test_control_errors") then
                log(ID_LOG_HDR, "TC-MM-23 control packets of failed transfers, halt and drain");
                Mem_v.fill(0, region(1), 65536, 45);
                Len_v := minimum(100, MaxLen_c);
                Res_v := Obs.ResCount;
                C0_v  := Obs.CntrlCount;
                -- Length 0, beyond the top of the address space, SLVERR on a read beat: each gives its control packet
                ExpApp_v(0) := appOf(200);
                sendCmd(region(1), 0, app => appOf(200));
                waitRes(Res_v + 1);
                checkRes(Res_v, 0, '1', ErrInt_c, "command of length 0");
                ExpApp_v(1) := appOf(201);
                sendCmd(topAddr - Len_v + 2, Len_v, app => appOf(201));
                waitRes(Res_v + 2);
                checkRes(Res_v + 1, 0, '1', ErrDec_c, "buffer beyond the top");
                Mem_v.setError(0, 0, region(2), region(2), ErrSlv_c, TbDirRead);
                Mem_v.fill(0, region(2), Len_v, 46);
                ExpApp_v(2) := appOf(202);
                expect(region(2), Len_v);
                sendCmd(region(2), Len_v, app => appOf(202));
                streamDone;
                waitRes(Res_v + 3);
                checkRes(Res_v + 2, Len_v, '1', ErrSlv_c, "SLVERR on a read beat");
                Mem_v.clearErrors(0);
                checkCntrl(C0_v, 3, "control packets of the failed transfers");

                -- Halt with two control packets waiting at a stalled sink: Stopped rises first, both follow
                C0_v            := Obs.CntrlCount;
                CntrlReady.Hold <= '1';

                for k in 0 to 1 loop
                    ExpApp_v(k) := appOf(210 + k);
                    expect(region(1) + k * 4096, Len_v);
                    sendCmd(region(1) + k * 4096, Len_v, app => appOf(210 + k));
                end loop;

                streamDone;
                waitRes(Res_v + 5);
                ChRun           <= '0';
                odmaWaitHigh(Stopped, 1 ms, "Stopped with control packets waiting");
                cycles(20);
                check_value(Obs.CntrlCount, C0_v, ERROR, "the control packets still wait after the halt");
                CntrlReady.Hold <= '0';
                checkCntrl(C0_v, 2, "control packets sent after the halt");
                ChRun           <= '1';
                cycles(2);

                -- Drain with control packets waiting: no control beat; after Rst none remains
                C0_v            := Obs.CntrlCount;
                CntrlReady.Hold <= '1';

                for k in 0 to 1 loop
                    expect(region(1) + k * 4096, Len_v);
                    sendCmd(region(1) + k * 4096, Len_v, app => appOf(220 + k));
                end loop;

                streamDone;
                waitRes(Res_v + 7);
                ChDrain         <= '1';
                cycles(2);
                CntrlReady.Hold <= '0';
                Cnt_v           := Obs.CntrlBeats;
                cycles(100);
                check_value(Obs.CntrlBeats, Cnt_v, ERROR, "no control beat during the drain");
                RstIn           <= '1';
                cycles(2);
                RstIn           <= '0';
                ChDrain         <= '0';
                cycles(20);
                check_value(Obs.CntrlCount, C0_v, ERROR, "no control packet after the reset");
                ExpApp_v(0)     := appOf(230);
                expect(region(3), Len_v);
                Mem_v.fill(0, region(3), Len_v, 47);
                sendCmd(region(3), Len_v, app => appOf(230));
                streamDone;
                checkCntrl(C0_v, 1, "the control packet of the command after the reset");
                cycles(50);
                check_value(Obs.CntrlCount, C0_v + 1, ERROR, "exactly one control packet after the reset");

            elsif run("test_long_transfer") then
                log(ID_LOG_HDR, "TC-MM-14 a long transfer with backpressure");
                Len_v         := minimum(MaxLen_c, maximum(65536, 16384 * StreamBytes_c));
                Mem_v.fill(0, region(1), Len_v, 33);
                Mem_v.setStall(0, 30);
                Ready.Percent <= 50;
                transfer(region(1), Len_v, "long transfer");
            end if;

        end loop;

        check_value(Obs.StreamErr, 0, ERROR, "errors of the stream checker");
        odmaTestEnd(runner);
        wait;
    end process;

end architecture;
