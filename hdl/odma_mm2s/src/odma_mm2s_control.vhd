---------------------------------------------------------------------------------------------------
-- Copyright (c) 2026 by Julian Schneider
-- Authors: Julian Schneider
---------------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------------
-- Description
---------------------------------------------------------------------------------------------------
-- Control stream of the MM2S channel (MM-3, phase c): takes APP0 to APP4 of every accepted
-- command with the start of packet into an FT buffer and sends them as one control packet, the
-- flag word 0xA0000000 followed by APP0 to APP4, six beats of 32 bits with TLast on the last.
--
-- Documentation: hdl/odma_mm2s/docs/architecture.md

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
entity odma_mm2s_control is
    port (
        -- Control Signals
        Clk           : in    std_logic;
        Rst           : in    std_logic;
        Drain         : in    std_logic;
        -- Accepted command with the start of packet
        Push          : in    std_logic;
        Push_App      : in    std_logic_vector(159 downto 0);
        Room          : out   std_logic;
        -- Control stream
        M_Cntrl_Data  : out   std_logic_vector(31 downto 0);
        M_Cntrl_Keep  : out   std_logic_vector(3 downto 0);
        M_Cntrl_Last  : out   std_logic;
        M_Cntrl_Valid : out   std_logic;
        M_Cntrl_Ready : in    std_logic;
        -- FT control buffer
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
architecture rtl of odma_mm2s_control is

    -- Control packets the buffer holds (architecture section 9.2)
    constant Depth_c : positive := 4;
    -- Flag word of a control packet (interpretation I15)
    constant Flag_c  : std_logic_vector(31 downto 0) := x"A0000000";

    -- Control buffer
    signal Buf_OutData  : std_logic_vector(159 downto 0);
    signal Buf_OutValid : std_logic;
    signal Buf_OutReady : std_logic;
    signal Buf_OutSec   : std_logic;
    signal Buf_OutDed   : std_logic;
    signal BufInjFlip   : std_logic_vector(eccCodewordWidth(160) - 1 downto 0);

    -- Width converter
    signal Conv_InData   : std_logic_vector(191 downto 0);
    signal Conv_OutData  : std_logic_vector(31 downto 0);
    signal Conv_OutValid : std_logic;
    signal Conv_OutReady : std_logic;
    signal Conv_OutLast  : std_logic;

begin

    -- *** Control buffer: APP0 to APP4 of the control packets that wait ***
    BufInjFlip <= flipPattern(BufInjFlip'length, EccInj_Double, EccInj_Data);

    i_buf : entity olo.olo_ft_fifo_sync
        generic map (
            Width_g => 160,
            Depth_g => Depth_c
        )
        port map (
            Clk               => Clk,
            Rst               => Rst,
            In_Data           => Push_App,
            In_Valid          => Push,
            In_Ready          => Room,
            Out_Data          => Buf_OutData,
            Out_Valid         => Buf_OutValid,
            Out_Ready         => Buf_OutReady,
            Out_EccSec        => Buf_OutSec,
            Out_EccDed        => Buf_OutDed,
            In_ErrInj_BitFlip => BufInjFlip,
            In_ErrInj_Valid   => EccInj_Valid
        );

    -- One event per entry read from the buffer
    Ecc_Sec <= Buf_OutSec and Buf_OutValid and Buf_OutReady;
    Ecc_Ded <= Buf_OutDed and Buf_OutValid and Buf_OutReady;

    -- *** Width converter: the flag word and APP0 to APP4 as six beats, the lowest word first ***
    Conv_InData <= Buf_OutData & Flag_c;

    i_conv : entity olo.olo_base_wconv_xn2n
        generic map (
            InWidth_g  => 192,
            OutWidth_g => 32
        )
        port map (
            Clk       => Clk,
            Rst       => Rst,
            In_Data   => Conv_InData,
            In_Valid  => Buf_OutValid,
            In_Ready  => Buf_OutReady,
            In_Last   => '1',
            Out_Data  => Conv_OutData,
            Out_Valid => Conv_OutValid,
            Out_Ready => Conv_OutReady,
            Out_Last  => Conv_OutLast
        );

    -- *** Control stream: no beat during a drain (MM-CS-05) ***
    Conv_OutReady <= M_Cntrl_Ready and not Drain;
    M_Cntrl_Data  <= Conv_OutData;
    M_Cntrl_Keep  <= "1111";
    M_Cntrl_Last  <= Conv_OutLast;
    M_Cntrl_Valid <= Conv_OutValid and not Drain;

end architecture;
