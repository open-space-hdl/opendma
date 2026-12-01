---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Status stream of the S2MM channel (S2-3, phase c): takes words 2 to 6 of every status packet
-- as APP0 to APP4 into an FT buffer, offers them to the descriptor engine in order and drops
-- the status packets of the packets of the S2MM stream port that a halt cut off or discarded
-- when the channel starts again.
--
-- Documentation: hdl/odma_s2mm/docs/architecture.md

---------------------------------------------------------------------------------------------------
-- Libraries
---------------------------------------------------------------------------------------------------
library ieee;
    use ieee.std_logic_1164.all;
    use ieee.numeric_std.all;

library olo;
    use olo.olo_ft_pkg_ecc.all;

library work;
    use work.odma_pkg.all;

---------------------------------------------------------------------------------------------------
-- Entity
---------------------------------------------------------------------------------------------------
entity odma_s2mm_status is
    port (
        -- Control Signals
        Clk           : in    std_logic;
        Rst           : in    std_logic;
        Run           : in    std_logic;
        Drain         : in    std_logic;
        -- Handshakes of the S2MM stream port
        Port_Beat     : in    std_logic;
        Port_Last     : in    std_logic;
        -- Status stream
        S_Sts_Data    : in    std_logic_vector(31 downto 0);
        S_Sts_Keep    : in    std_logic_vector(3 downto 0);
        S_Sts_Last    : in    std_logic;
        S_Sts_Valid   : in    std_logic;
        S_Sts_Ready   : out   std_logic;
        -- Status packets to the descriptor engine
        Sts_Valid     : out   std_logic;
        Sts_Ready     : in    std_logic;
        Sts_App       : out   std_logic_vector(159 downto 0);
        -- FT status buffer
        Ecc_Sec       : out   std_logic;
        Ecc_Ded       : out   std_logic;
        EccInj_Valid  : in    std_logic;
        EccInj_Double : in    std_logic;
        EccInj_Data   : in    std_logic
    );
end entity;

---------------------------------------------------------------------------------------------------
-- Architecture
---------------------------------------------------------------------------------------------------
architecture rtl of odma_s2mm_status is

    -- Status packets the buffer holds (architecture section 9.2)
    constant Depth_c : positive := 4;

    type TwoProcess_r is record
        First     : std_logic;              -- The next word of the converter starts a status packet
        InPkt     : std_logic;              -- A packet is open at the S2MM stream port
        RunPrev   : std_logic;
        Unclaimed : unsigned(7 downto 0);   -- Packets started at the port without a status packet taken
        Drop      : unsigned(15 downto 0);  -- Status packets still to drop
    end record;

    signal r, r_next : TwoProcess_r;

    -- Width converter
    signal Conv_InValid  : std_logic;
    signal Conv_InReady  : std_logic;
    signal Conv_OutData  : std_logic_vector(191 downto 0);
    signal Conv_OutEna   : std_logic_vector(5 downto 0);
    signal Conv_OutValid : std_logic;
    signal Conv_OutReady : std_logic;
    signal Conv_OutLast  : std_logic;

    -- Status buffer
    signal Buf_InData   : std_logic_vector(159 downto 0);
    signal Buf_InValid  : std_logic;
    signal Buf_InReady  : std_logic;
    signal Buf_OutData  : std_logic_vector(159 downto 0);
    signal Buf_OutValid : std_logic;
    signal Buf_OutReady : std_logic;
    signal Buf_OutSec   : std_logic;
    signal Buf_OutDed   : std_logic;
    signal BufInjFlip   : std_logic_vector(eccCodewordWidth(160) - 1 downto 0);

    -- Pairing
    signal DropPop  : std_logic;
    signal StsValid : std_logic;

begin

    -- *** Width converter: up to six words of a status packet in one word; no word during a drain (S2-SS-04) ***
    Conv_InValid <= S_Sts_Valid and not Drain;
    S_Sts_Ready  <= Conv_InReady and not Drain;

    i_conv : entity olo.olo_base_wconv_n2xn
        generic map (
            InWidth_g  => 32,
            OutWidth_g => 192
        )
        port map (
            Clk         => Clk,
            Rst         => Rst,
            In_Data     => S_Sts_Data,
            In_Valid    => Conv_InValid,
            In_Ready    => Conv_InReady,
            In_Last     => S_Sts_Last,
            Out_Data    => Conv_OutData,
            Out_WordEna => Conv_OutEna,
            Out_Valid   => Conv_OutValid,
            Out_Ready   => Conv_OutReady,
            Out_Last    => Conv_OutLast
        );

    -- The first output word of a packet goes to the buffer without the flag word, the words a short packet does not
    -- carry 0; later output words of a long packet are dropped (S2-SS-02, interpretation I16)
    g_app : for i in 0 to 4 generate
        Buf_InData(32 * i + 31 downto 32 * i) <= Conv_OutData(32 * i + 63 downto 32 * i + 32)
                                                 when Conv_OutEna(i + 1) = '1' else
                                                 (others => '0');
    end generate;

    Buf_InValid   <= Conv_OutValid and r.First;
    Conv_OutReady <= Buf_InReady or not r.First;

    -- *** Status buffer ***
    BufInjFlip <= flipPattern(BufInjFlip'length, EccInj_Double, EccInj_Data);

    i_buf : entity olo.olo_ft_fifo_sync
        generic map (
            Width_g => 160,
            Depth_g => Depth_c
        )
        port map (
            Clk               => Clk,
            Rst               => Rst,
            In_Data           => Buf_InData,
            In_Valid          => Buf_InValid,
            In_Ready          => Buf_InReady,
            Out_Data          => Buf_OutData,
            Out_Valid         => Buf_OutValid,
            Out_Ready         => Buf_OutReady,
            Out_EccSec        => Buf_OutSec,
            Out_EccDed        => Buf_OutDed,
            In_ErrInj_BitFlip => BufInjFlip,
            In_ErrInj_Valid   => EccInj_Valid
        );

    -- One event per entry read from the buffer, also a dropped one
    Ecc_Sec <= Buf_OutSec and Buf_OutValid and Buf_OutReady;
    Ecc_Ded <= Buf_OutDed and Buf_OutValid and Buf_OutReady;

    -- *** Pairing with the packets of the S2MM stream port (S2-SS-03, architecture section 9.3) ***
    DropPop      <= '1' when Buf_OutValid = '1' and r.Drop /= 0 else '0';
    StsValid     <= '1' when Buf_OutValid = '1' and r.Drop = 0 and Drain = '0' else '0';
    Buf_OutReady <= DropPop or (StsValid and Sts_Ready);
    Sts_Valid    <= StsValid;
    Sts_App      <= Buf_OutData;

    p_comb : process (all) is
        variable v       : TwoProcess_r;
        variable Start_v : std_logic;
        variable Claim_v : std_logic;
    begin
        v := r;

        -- Start of a status packet at the converter output
        if Conv_OutValid = '1' and Conv_OutReady = '1' then
            v.First := Conv_OutLast;
        end if;

        -- Packets that start at the S2MM stream port and status packets taken by the engine
        Start_v := Port_Beat and not r.InPkt;
        if Port_Beat = '1' then
            v.InPkt := not Port_Last;
        end if;
        Claim_v   := StsValid and Sts_Ready;
        v.RunPrev := Run;
        if Run = '1' and r.RunPrev = '0' then
            -- Start of the channel: the status packets of the packets that took none are dropped
            v.Drop      := r.Drop + r.Unclaimed;
            v.Unclaimed := (others => '0');
            if Start_v = '1' then
                v.Unclaimed := to_unsigned(1, v.Unclaimed'length);
            end if;
        else
            if Start_v = '1' then
                v.Unclaimed := v.Unclaimed + 1;
            end if;
            -- Every status packet taken belongs to a packet that started; the count does not go below 0
            if Claim_v = '1' and v.Unclaimed /= 0 then
                v.Unclaimed := v.Unclaimed - 1;
            end if;
        end if;
        if DropPop = '1' then
            v.Drop := v.Drop - 1;
        end if;

        r_next <= v;
    end process;

    p_seq : process (Clk) is
    begin
        if rising_edge(Clk) then
            r <= r_next;
            if Rst = '1' then
                r.First     <= '1';
                r.InPkt     <= '0';
                r.RunPrev   <= '0';
                r.Unclaimed <= (others => '0');
                r.Drop      <= (others => '0');
            end if;
        end if;
    end process;

end architecture;
