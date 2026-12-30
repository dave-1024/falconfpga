------------------------------------------------------------------------
----                                                                ----
---- WF68K30L IP Core: Address register logic.                      ----
----                                                                ----
---- Description:                                                   ----
---- This module provides the address registers, stack pointers,    ----
---- the address arithmetics, the program counter logic and the SFC ----
---- and DFC registers. The address registers are accessible by two ----
---- read and two write ports simultaneously. For more information  ----
---- refer to the MC68030 User' Manual.                             ----
----                                                                ----
---- Author(s):                                                     ----
---- - Wolfgang Foerster, wf@experiment-s.de; wf@inventronik.de     ----
----                                                                ----
------------------------------------------------------------------------
----                                                                ----
---- Copyright © 2014-2019 Wolfgang Foerster Inventronik GmbH.      ----
----                                                                ----
---- This documentation describes Open Hardware and is licensed     ----
---- under the CERN OHL v. 1.2. You may redistribute and modify     ----
---- this documentation under the terms of the CERN OHL v.1.2.      ----
---- (http://ohwr.org/cernohl). This documentation is distributed   ----
---- WITHOUT ANY EXPRESS OR IMPLIED WARRANTY, INCLUDING OF          ----
---- MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A        ----
---- PARTICULAR PURPOSE. Please see the CERN OHL v.1.2 for          ----
---- applicable conditions                                          ----
----                                                                ----
------------------------------------------------------------------------
-- 
-- Revision History
-- 
-- Revision 2K14B 20141201 WF
--   Initial Release.
-- Revision 2K16A 20160620 WF
--   Minor optimizations.
-- Revision 2K18A 20180620 WF
--   Changed ADR_ATN logic to be valid one clock cycle earlier.
--   Fixed PC restoring during exception processing.
--   Fixed the writing ISP_REG during EXG instruction with two address registers.
--   Fixed writing the stack pointer registers (MSBIT is used now).
--   The address registers are always written long.
--   Bugfix: exception handler do not increment and decrement the USP any more.
--   MOVEM-Fix: the effective address in memory to register is stored (STORE_AEFF) not to be overwritten in case the addressing register is also loaded.
-- Revision 2K19A 2019## WF
--   Removed ADR_ATN. We do not need this any more.
-- FalconFPGA modifications (David Dunne, github.com/dave-1024/falconfpga), CERN OHL v1.2.
-- Changes are tagged Fnn in the code. Dates are from git history.
-- Base: WF68K30L 2K19A (this repo's import of 2026-09-24).
--   2026-09-30 F8: master stack decrement when building frames with M=1.
--   2026-09-30 F16/F17/F19/F20: full-format EA base/index suppress (An and PC).
--   2026-09-30 COLD: MSBIT reset; single ISP write chain.
--   2026-10-14 DIAG: DBG_EXC/DBG_ADR/DBG_A5 debug ports (unused ports are removed).
--   2026-11-10 F157c: at STORE_ADR_FORMAT, latch a Dn index from INDEX_LIVE (that
--     Dn) rather than INDEX_IN (DR read port 1). Phase B writes in EXECUTE and
--     UNMARKs without WRITEBACK, so brief/(bd,Dn.w*SCALE) STORE can happen after
--     INDEX_PEND has already dropped; port 1 is no longer the index.
--   2026-11-23 F169: MSBIT (which stack pointer an A7 write uses) follows a new AR_MARK_USED even in the
--     clock of the previous operation's UNMARK (user-mode UNLK after a memory write wrote the ISP).
--   2026-11-24 F171: ADR_FAST_MV loads ADR_WB in the ADR_MARK_USED clock from the unregistered effective
--     address (ADR_EFF_NXT = the D input of ADR_EFF_I), the value the DELAY path loads one clock later.
-- 

use work.WF68K30L_PKG.all;

library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_unsigned.all;

entity WF68K30L_ADDRESS_REGISTERS is
    port (
        CLK                 : in std_logic;
        RESET               : in bit;

        -- Address and data:
        AR_IN_1             : in std_logic_vector(31 downto 0);
        AR_IN_2             : in std_logic_vector(31 downto 0);
        AR_OUT_1            : out std_logic_vector(31 downto 0);
        AR_OUT_2            : out std_logic_vector(31 downto 0);
        AR_FWD_1_EN         : out bit; -- [P4] same-edge forward enable for ALU operands (AR_IN_1 folded into ALU_OP1/2_IN mux).
        AR_FWD_2_EN         : out bit; -- [P4] same-edge forward enable for ALU operands (AR_IN_1 folded into ALU_OP1/2_IN mux).
        INDEX_IN            : in std_logic_vector(31 downto 0);
        INDEX_LIVE          : in std_logic_vector(31 downto 0) := x"00000000"; -- [F97]
        INDEX_PEND          : in bit := '0';                                   -- [F97]
        IDX_SEL             : out std_logic_vector(2 downto 0);                -- [F97]
        PC                  : out std_logic_vector(31 downto 0); -- Program counter (or sPC) always word aligned.
        PC_EW_OFFSET        : in std_logic_vector(3 downto 0); -- Offset to the first address extension word.
        FETCH_MEM_ADR       : in bit;
        STORE_ADR_FORMAT    : in bit;
        STORE_ABS_HI        : in bit;
        STORE_ABS_LO        : in bit;
        STORE_D16           : in bit;
        STORE_D32_LO        : in bit;
        STORE_D32_HI        : in bit;
        STORE_DISPL         : in bit;
        STORE_MEM_ADR       : in bit;
        STORE_OD_HI         : in bit;
        STORE_OD_LO         : in bit;
        STORE_AEFF          : in bit;
        OP_SIZE             : in OP_SIZETYPE;

        ADR_OFFSET          : in std_logic_vector(31 downto 0);
        ADR_MARK_USED       : in bit;
        ADR_FAST            : in bit; -- [F3] Load the write address without the calculation delay.
        ADR_FAST_MV         : in bit; -- [F171] MOVE (An)/(An)+ destination: load ADR_WB from ADR_EFF_NXT now.
        ADR_FAST_MVF        : in bit; -- [F173] MOVE <mem>,(An) fast path: load ADR_WB from An (MVF_SEL) now.
        ADR_FAST_RMW        : in bit; -- [P4] RMW <mem>: load ADR_WB from ADR_EFF_I now.
        ADR_FAST_P2         : in bit; -- [P5f] MOVE PHASE2: load ADR_WB from ADR_EFF_VAR now.
        MVF_SEL             : in std_logic_vector(2 downto 0); -- [F173]
        MVF_BSY             : out bit; -- [F173] MVF_SEL marked in use.
        USE_APAIR           : in boolean;
        ADR_IN_USE          : out bit;

        ADR_MODE            : in std_logic_vector(2 downto 0);
        AMODE_SEL           : in std_logic_vector(2 downto 0);
        USE_DREG            : in bit; -- Use data register as address pointer.
        ADR_EFF             : out std_logic_vector(31 downto 0); -- This is the effective address.
        ADR_EFF_WB          : out std_logic_vector(31 downto 0); -- This is the effective address.

        DFC                 : out std_logic_vector(2 downto 0);
        DFC_WR              : in bit;
        SFC                 : out std_logic_vector(2 downto 0);
        SFC_WR              : in bit;

        ISP_DEC             : in bit;
        ISP_EARLY           : in bit; -- [XT1] Next stack long requested in the DATA_RDY clock: use ISP_M4.
        ISP_RD              : in bit;
        ISP_WR              : in bit;
        MSP_RD              : in bit;
        MSP_WR              : in bit;
        USP_RD              : in bit;
        USP_WR              : in bit;

        -- Registers controls:
        AR_MARK_USED        : in bit;
        AR_IN_USE           : out bit;
        AR_SEL_RD_1         : in std_logic_vector(2 downto 0);
        AR_SEL_RD_2         : in std_logic_vector(2 downto 0);
        AR_SEL_WR_1         : in std_logic_vector(2 downto 0);
        AR_SEL_WR_2         : in std_logic_vector(2 downto 0);
        AR_DEC              : in bit; -- Address register decrement.
        MV_SAVE             : in bit; -- [F126] MOVEM -(An) user mode: snapshot An.
        MV_RESTORE          : in bit; -- [F126] write fault: restore An (instruction restarts after RTE).
        AQ_WR               : in bit := '0'; -- [P139] An(AQ_SEL) <= An +/- AQ_Q (ADDQ/SUBQ #q,An, A0-A6 only).
        AQ_SEL              : in std_logic_vector(2 downto 0) := "000";
        AQ_SUB              : in bit := '0';
        AQ_Q                : in std_logic_vector(2 downto 0) := "000";
        AR_INC              : in bit; -- Address register increment.
        AR_WR_1             : in bit; -- Address register write.
        AR_WR_2             : in bit; -- Address register write.
        UNMARK              : in bit;

        EXT_WORD            : in std_logic_vector(15 downto 0);

        MBIT                : in std_logic;
        SBIT                : in std_logic;

        SP_ADD_DISPL        : in bit;
        RESTORE_ISP_PC      : in bit;

        -- Other controls:
        DISPLACEMENT        : in std_logic_vector(31 downto 0);
        PC_ADD_DISPL        : in bit;
        PC_INC              : in bit; -- Program counter increment.
        PC_LOAD             : in bit;
        PC_LOAD_ABSL        : in bit; -- [P5g] -- Program counter write.
        PC_RESTORE          : in bit;
        PC_OFFSET           : in std_logic_vector(7 downto 0);
        DBG_A5              : out std_logic_vector(31 downto 0); -- FalconFPGA DIAG (A5 for the exception probe)
        DBG_SP              : out std_logic_vector(31 downto 0); -- FalconFPGA DIAG STR: ISP
        DBG_AR              : out std_logic_vector(319 downto 0); -- [F77] DIAG_DUMP: A0..A6, USP, ISP, MSP
        DBG_IDX             : out std_logic_vector(239 downto 0); -- [F100] IDX_DEBUG latches (read via SDC cmd 10/11)
        CP_RSEL             : in std_logic_vector(2 downto 0) := "000"; -- [CP] sequencer read port (A7 = active SP)
        CP_ROUT             : out std_logic_vector(31 downto 0);
        CP_WR               : in bit := '0'; -- [CP] sequencer write port (lowest priority, core idle)
        CP_WSEL             : in std_logic_vector(2 downto 0) := "000";
        CP_WDATA            : in std_logic_vector(31 downto 0) := (others => '0');
        -- [TIMING-2026-12-23] Shadow copy of D0..D7 write ports for local INDEX_LIVE (avoids cross-chip DR_IDX_OUT route).
        DR_SH_IN_1          : in std_logic_vector(31 downto 0) := (others => '0');
        DR_SH_IN_2          : in std_logic_vector(31 downto 0) := (others => '0');
        DR_SH_SEL_WR_1      : in std_logic_vector(2 downto 0) := "000";
        DR_SH_SEL_WR_2      : in std_logic_vector(2 downto 0) := "000";
        DR_SH_SEL_ADH_2     : in std_logic_vector(2 downto 0) := "000";
        DR_SH_WR_1          : in bit := '0';
        DR_SH_WR_2          : in bit := '0';
        DR_SH_MARK_USED     : in bit := '0';
        DR_SH_DEC           : in bit := '0';
        DR_SH_OP_SIZE       : in OP_SIZETYPE := LONG;
        DR_SH_CP_WR         : in bit := '0';
        DR_SH_CP_WSEL       : in std_logic_vector(2 downto 0) := "000";
        DR_SH_CP_WSIZE      : in OP_SIZETYPE := LONG;
        DR_SH_CP_WDATA      : in std_logic_vector(31 downto 0) := (others => '0')
    );
end entity WF68K30L_ADDRESS_REGISTERS;
    
architecture BEHAVIOR of WF68K30L_ADDRESS_REGISTERS is
signal IDX_TRK : bit := '0';                                   -- [F97] INDEX follows the live Dn
signal IDX_N   : std_logic_vector(2 downto 0) := "000";
signal IDX_L   : std_logic := '0';
signal IDX_A   : std_logic := '0'; -- [AX1] tracked index is an An
signal AIDX_PEND : bit; -- [AX1] index An has a write-back pending
signal IDX_SEL_I : std_logic_vector(2 downto 0); -- [AX1] local copy; IDX_SEL is an out port (Gowin EX4967)
-- [F100] IDX_DEBUG: snapshot of an indexed EA at PC = DB_TARGET (xaaes env loop lea (1,a2,d0.l),a2).
-- Not reset (survives the MiNT COLD reboot after the fault). Pruned by synthesis when DBG_IDX is unused.
constant DB_TARGET : std_logic_vector(31 downto 0) := x"01FB114A";
signal INDEX_S  : std_logic_vector(31 downto 0) := (others => '0');
signal DB_ST    : integer range 0 to 7 := 0;
signal DB_CNT   : std_logic_vector(7 downto 0) := (others => '0');
signal DB_FL    : std_logic_vector(7 downto 0) := (others => '0');
signal DB_TRK   : std_logic_vector(7 downto 0) := (others => '0');
signal DB_IN, DB_LIVE0, DB_IDX2, DB_IDX6, DB_LIVE6, DB_EA6, DB_PC : std_logic_vector(31 downto 0) := (others => '0');
type AR_TYPE is array(0 to 6) of std_logic_vector(31 downto 0);
signal ADR_EFF_I        : std_logic_vector(31 downto 0);
signal ADR_EFF_NXT      : std_logic_vector(31 downto 0); -- [F171] D input of ADR_EFF_I (normal operation).
signal AR               : AR_TYPE; -- Address registers A0 to A6.
signal SP_ACT, SP_STEP, SP_INC, SP_MI, SP_DEC_MI, SP_DEC_U, SP_DISP, SP_DISP4 : std_logic_vector(31 downto 0); -- [AUD5]
signal AR_P1_CUR        : std_logic_vector(31 downto 0); -- [AUD2]
signal AR_P1_DELTA      : std_logic_vector(31 downto 0); -- [AUD2]
signal AR_P1_STEP       : std_logic_vector(31 downto 0); -- [AUD2]
signal AR_OUT_1_I       : std_logic_vector(31 downto 0);
signal AR_OUT_2_I       : std_logic_vector(31 downto 0);
signal AR_FWD_BASE      : bit; -- [P4] shared AR_WR_1 + SP-bank check for AR_FWD_1_EN / AR_FWD_2_EN.
signal ADR_WB           : std_logic_vector(32 downto 0);
signal AR_PNTR_1        : integer range 0 to 7;
signal MV_SNAP          : std_logic_vector(31 downto 0); -- [F126]
signal MV_PNTR          : integer range 0 to 7;
signal MV_VALID         : bit := '0';
signal AR_PNTR_2        : integer range 0 to 7;
signal AR_PNTR_WB_1     : integer range 0 to 7;
signal AR_PNTR_WB_2     : integer range 0 to 7;
signal AR_USED_1        : std_logic_vector(3 downto 0);
signal AR_USED_2        : std_logic_vector(3 downto 0);
signal B_S              : std_logic := '0'; -- Base register suppress.
signal BD_SIZE          : std_logic_vector(1 downto 0); -- Indexed / Indirect.
signal DFC_REG          : std_logic_vector(2 downto 0); -- Special function code registers.
signal F_E              : std_logic; -- Full extension word.
signal I_IS             : std_logic_vector(2 downto 0); -- Indexed / Indirect.
signal I_S              : std_logic; -- Index suppress.
signal ISP_REG          : std_logic_vector(31 downto 0); -- Interrupt stack pointer (refers to A7'' in the supervisor mode).
signal ISP_M4           : std_logic_vector(31 downto 0) := (others => '0'); -- [XT1] Registered ISP - 4 (one clock behind ISP_REG).
signal MSBIT            : std_logic_vector(1 downto 0);
signal MSP_REG          : std_logic_vector(31 downto 0); -- Master stack pointer (refers to A7' in the supervisor mode).
signal PC_I             : std_logic_vector(31 downto 0); -- Active program counter.
signal ABS_HI_Q             : std_logic_vector(15 downto 0); -- [P5g]
signal SCALE            : std_logic_vector(1 downto 0); -- Scale information for the index.
signal SFC_REG          : std_logic_vector(2 downto 0); -- Special function code registers.
signal AQ_QV            : std_logic_vector(31 downto 0); -- [P139]
signal AQ_SUM           : std_logic_vector(31 downto 0); -- [P139]
signal AQ_IDX           : integer range 0 to 6; -- [P139]
signal USP_REG          : std_logic_vector(31 downto 0); -- User stack pointer (refers to A7 in the user mode.).
type DR_SH_TYPE is array(0 to 7) of std_logic_vector(31 downto 0);
signal DR_SH            : DR_SH_TYPE := (others => (others => '0')); -- Local shadow of D0..D7 for INDEX_LIVE
signal DR_SH_SEL_WR_I1  : std_logic_vector(2 downto 0) := "000";
signal DR_SH_SEL_WR_I2  : std_logic_vector(2 downto 0) := "000";
signal INDEX_LIVE_EXT   : std_logic_vector(31 downto 0);
signal INDEX_LIVE_TRK   : std_logic_vector(31 downto 0);
attribute syn_preserve : integer;
attribute syn_preserve of DR_SH : signal is 1;
attribute syn_preserve of DR_SH_SEL_WR_I1 : signal is 1;
attribute syn_preserve of DR_SH_SEL_WR_I2 : signal is 1;
begin
    -- [TIMING-2026-12-23] Local D0..D7 shadow for indexed EA (identical state to WF68K30L_DATA_REGISTERS.DR).
    -- [TIMING-2026-12-30] Read both registered selectors in parallel so late STORE_ADR_FORMAT (from NEXT_FETCH_STATE)
    -- does not drive a fanout-132 select ahead of the 8x32 DR_SH mux into ADR_EFF_I.
    INDEX_LIVE_EXT <= DR_SH(conv_integer(EXT_WORD(14 downto 12)));
    INDEX_LIVE_TRK <= DR_SH(conv_integer(IDX_N));

    P_DR_SH_SEL: process
    begin
        wait until CLK = '1' and CLK' event;
        if DR_SH_MARK_USED = '1' then
            DR_SH_SEL_WR_I1 <= DR_SH_SEL_WR_1;
            DR_SH_SEL_WR_I2 <= DR_SH_SEL_WR_2;
        end if;
    end process P_DR_SH_SEL;

    P_DR_SH_REG: process
    begin
        wait until CLK = '1' and CLK' event;
        if RESET = '1' then
            DR_SH <= (others => (others => '0'));
        end if;
        if DR_SH_CP_WR = '1' then
            case DR_SH_CP_WSIZE is
                when LONG => DR_SH(conv_integer(DR_SH_CP_WSEL)) <= DR_SH_CP_WDATA;
                when WORD => DR_SH(conv_integer(DR_SH_CP_WSEL))(15 downto 0) <= DR_SH_CP_WDATA(15 downto 0);
                when Byte => DR_SH(conv_integer(DR_SH_CP_WSEL))(7 downto 0) <= DR_SH_CP_WDATA(7 downto 0);
            end case;
        end if;
        if DR_SH_WR_1 = '1' then
            case DR_SH_OP_SIZE is
                when LONG => DR_SH(conv_integer(DR_SH_SEL_WR_I1)) <= DR_SH_IN_1;
                when WORD => DR_SH(conv_integer(DR_SH_SEL_WR_I1))(15 downto 0) <= DR_SH_IN_1(15 downto 0);
                when Byte => DR_SH(conv_integer(DR_SH_SEL_WR_I1))(7 downto 0) <= DR_SH_IN_1(7 downto 0);
            end case;
        end if;
        if DR_SH_WR_2 = '1' then
            case DR_SH_OP_SIZE is
                when LONG => DR_SH(conv_integer(DR_SH_SEL_WR_I2)) <= DR_SH_IN_2;
                when WORD => DR_SH(conv_integer(DR_SH_SEL_WR_I2))(15 downto 0) <= DR_SH_IN_2(15 downto 0);
                when Byte => DR_SH(conv_integer(DR_SH_SEL_WR_I2))(7 downto 0) <= DR_SH_IN_2(7 downto 0);
            end case;
        end if;
        if DR_SH_DEC = '1' then
            DR_SH(conv_integer(DR_SH_SEL_ADH_2))(15 downto 0) <= DR_SH(conv_integer(DR_SH_SEL_ADH_2))(15 downto 0) - 1;
        end if;
    end process P_DR_SH_REG;
    IDX_SEL_I <= EXT_WORD(14 downto 12) when STORE_ADR_FORMAT = '1' else IDX_N; -- [F97]
    IDX_SEL <= IDX_SEL_I;
    -- [AX1] Same hazard as F97 for an An index: moveal (d,a6),a0 / movea.w d6,a1 / move.b (0,a0,a1.l),d0
    -- (TOS 4.04 form_alert parser $E226F2) used the old A1 -> "|" seen as "||" -> 4th button -> BERR $FF1100.
    -- Use IDX_SEL_I, not the out port IDX_SEL (Gowin EX4967 dropped AIDX_PEND in S8h).
    AIDX_PEND <= '1' when AR_USED_1(3) = '1' and AR_USED_1(2 downto 0) = IDX_SEL_I else
                 '1' when AR_USED_2(3) = '1' and AR_USED_2(2 downto 0) = IDX_SEL_I else '0';
    DBG_A5 <= AR(5); -- FalconFPGA DIAG
    DBG_SP <= ISP_REG; -- FalconFPGA DIAG STR
    DBG_AR <= AR(0) & AR(1) & AR(2) & AR(3) & AR(4) & AR(5) & AR(6) & USP_REG & ISP_REG & MSP_REG; -- [F77]
    INBUFFER: process
    begin
        wait until CLK = '1' and CLK' event;
        if AR_MARK_USED = '1' then
            AR_PNTR_WB_1 <= conv_integer(AR_SEL_WR_1);
            AR_PNTR_WB_2 <= conv_integer(AR_SEL_WR_2);
        end if;
    end process INBUFFER;

    AR_PNTR_1 <= conv_integer(AR_SEL_RD_1);
    -- [P139] Quick operand 1..8 (000 = 8), long add/subtract on the selected An (flops only; AQ_WR is the enable).
    AQ_QV <= x"0000000" & '1' & "000" when AQ_Q = "000" else x"0000000" & '0' & AQ_Q;
    AQ_IDX <= conv_integer(AQ_SEL) when AQ_SEL /= "111" else 0; -- A7 never written through AQ (AQ_WR guard).
    AQ_SUM <= AR(AQ_IDX) - AQ_QV when AQ_SUB = '1' else AR(AQ_IDX) + AQ_QV;
    -- synthesis translate_off
    P_AQ_CHK: process
    begin
        wait until CLK = '1' and CLK' event;
        assert not (AQ_WR = '1' and ((AR_WR_1 = '1' and AR_PNTR_WB_1 = conv_integer(AQ_SEL)) or
                                     (AR_WR_2 = '1' and AR_PNTR_WB_2 = conv_integer(AQ_SEL)) or
                                     ((AR_INC = '1' or AR_DEC = '1') and AR_PNTR_1 = conv_integer(AQ_SEL)) or
                                     MV_RESTORE = '1' or AQ_SEL = "111"))
            report "P139: AQ write collides with another address register write" severity failure;
    end process P_AQ_CHK;
    -- synthesis translate_on
    AR_PNTR_2 <= conv_integer(AR_SEL_RD_2);

    P_IN_USE: process
    begin
        wait until CLK = '1' and CLK' event;
        -- [P4] A new mark wins over the release of the previous write-back in the same clock
        -- (as [F141] DR_USED_1 in data_registers.vhd and [F169] MSBIT below).
        if RESET = '1' then
            AR_USED_1(3) <= '0';
            AR_USED_2(3) <= '0';
        elsif AR_MARK_USED = '1' then
            AR_USED_1 <= '1' & AR_SEL_WR_1;
            if USE_APAIR = true then
                AR_USED_2 <= '1' & AR_SEL_WR_2;
            elsif UNMARK = '1' then
                AR_USED_2(3) <= '0';
            end if;
        elsif UNMARK = '1' then
            AR_USED_1(3) <= '0';
            AR_USED_2(3) <= '0';
        end if;
        -- [COLD] 68030 reset SR is S=1 M=0.  MSBIT had no reset and
        -- only updated on AR_MARK_USED, so move.l %sp could write
        -- USP/MSP while exception stacking still used ISP.
        -- [F169] A new AR_MARK_USED in the same clock as the previous operation's UNMARK takes MSBIT
        -- from the current mode. Since F167_LU_GO, UNLK enters SWITCH_STATE (mark, then An -> A7 write)
        -- in the last clock of a previous memory WRITE_DEST. UNMARK used to win and set MSBIT to "01",
        -- so in user mode UNLK wrote A6 to the ISP and USP kept the old SP (TOS 2.06 hung at the AES
        -- busy bee; RTS returned through the wrong stack). AR_USED keeps the old UNMARK priority.
        if RESET = '1' then
            MSBIT <= "01";
        elsif AR_MARK_USED = '1' then
            MSBIT <= MBIT & SBIT;
        elsif UNMARK = '1' then
            MSBIT <= "01";
        end if;
    end process P_IN_USE; 

    -- [F116] While a full-format EA tracks a pending write-back of its index Dn (IDX_TRK, F97), report the
    -- address unit busy so the control unit holds the EA calculation (FETCH_D_LO/FETCH_MEMADR/ABS -> SWITCH_STATE
    -- for LEA/PEA, operand fetch) until INDEX holds the written value. F97 alone covered single-clock writers
    -- (lsl, add); after MULS/MULU the next PEA/LEA (bd,Dn) used Dn from before the multiply (XaAES +$3266).
    AR_IN_USE <= '1' when IDX_TRK = '1' else
                 '0' when AR_USED_1(2 downto 0) = "111" and SBIT = '1' and MSBIT(1) /= MBIT else -- Wrong stack pointer.
                 '0' when AR_USED_2(2 downto 0) = "111" and SBIT = '1' and MSBIT(1) /= MBIT else -- Wrong stack pointer.
                 '1' when AR_USED_1(3) = '1' and AR_USED_1(2 downto 0) = AR_SEL_RD_1 else
                 '1' when AR_USED_1(3) = '1' and AR_USED_1(2 downto 0) = AR_SEL_RD_2 else
                 '1' when AR_USED_2(3) = '1' and AR_USED_2(2 downto 0) = AR_SEL_RD_1 else
                 '1' when AR_USED_2(3) = '1' and AR_USED_2(2 downto 0) = AR_SEL_RD_2 else '0';

    AR_OUT_1 <= AR_OUT_1_I;
    AR_OUT_2 <= AR_OUT_2_I;
    -- [P4] Same-edge forward for ALU operands only (as [F157o] DR_FWD_1/DR_FWD_2).
    -- Address register writes are always full 32-bit; never forward over explicit ISP/MSP/USP reads
    -- (MOVEC/MOVE_USP) and skip A7 when SBIT/MBIT selects a different SP bank than MSBIT.
    AR_FWD_BASE <= '1' when AR_WR_1 = '1' and
                            not (AR_PNTR_WB_1 = 7 and (MSBIT(0) /= SBIT or (SBIT = '1' and MSBIT(1) /= MBIT))) else '0';
    AR_FWD_1_EN <= '1' when AR_FWD_BASE = '1' and ISP_RD = '0' and MSP_RD = '0' and USP_RD = '0' and
                            AR_PNTR_WB_1 = AR_PNTR_1 else '0';
    AR_FWD_2_EN <= '1' when AR_FWD_BASE = '1' and AR_PNTR_WB_1 = AR_PNTR_2 else '0';

    -- [F173] MOVE <mem>,(An) fast path (control F173_MVF): ADR_FAST_MVF loads ADR_WB from AR port 2 (pointed at the
    -- destination by control during FETCH_OPERAND, [F173b]) in the read-ready clock. Own load enable, not through
    -- ADR_MARK_USED; ADR_EFF untouched. MVF_BSY: the destination An is still marked by an earlier operation.
    MVF_BSY <= '1' when IDX_TRK = '1' else
               '1' when AR_USED_1(3) = '1' and AR_USED_1(2 downto 0) = MVF_SEL else
               '1' when AR_USED_2(3) = '1' and AR_USED_2(2 downto 0) = MVF_SEL else '0';
    -- synthesis translate_off
    P_F173_CHK: process
    begin
        wait until CLK = '1' and CLK' event;
        assert not (ADR_FAST_MVF = '1' and MVF_BSY = '1')
            report "F173: MOVE fast-path destination An loaded while marked in use" severity failure;
        assert not (ADR_FAST_MVF = '1' and AR_SEL_RD_2 /= MVF_SEL)
            report "F173b: AR port 2 does not point at the MOVE destination" severity failure;
        assert not (ADR_FAST_MVF = '1' and (ADR_MARK_USED = '1' or UNMARK = '1'))
            report "F173b: fast-path ADR_WB load collides with ADR_MARK_USED/UNMARK" severity failure;
    end process P_F173_CHK;
    -- synthesis translate_on

    ADR_IN_USE <= '1' when ADR_WB(32) = '1' and ADR_WB(31 downto 2) = ADR_EFF_I(31 downto 2) else -- Actual long word address.
                  '1' when ADR_WB(32) = '1' and ADR_WB(31 downto 2) - '1' = ADR_EFF_I(31 downto 2) else -- Lock a misaligned access.
                  '1' when ADR_WB(32) = '1' and ADR_WB(31 downto 2) + '1' = ADR_EFF_I(31 downto 2) else '0'; -- Lock a misaligned access.

    ADR_FORMAT: process
    begin
        wait until CLK = '1' and CLK' event;
        if STORE_ADR_FORMAT = '1' then
            SCALE <= EXT_WORD(10 downto 9);
            F_E <= EXT_WORD(8);
            B_S <= EXT_WORD(7);
            I_S <= EXT_WORD(6);
            BD_SIZE <= EXT_WORD(5 downto 4);
            I_IS <= EXT_WORD(2 downto 0);
        end if;
    end process ADR_FORMAT;

    ADDRESS_MODES: process(ADR_MODE, AMODE_SEL, AR, AR_IN_1, AR_PNTR_1, B_S, 
                           CLK, F_E, FETCH_MEM_ADR, I_S, I_IS, ISP_REG, ISP_M4, ISP_EARLY, MBIT, MSP_REG, 
                           PC_EW_OFFSET, PC_I, RESTORE_ISP_PC, SBIT, USE_DREG, USP_REG)
    -- The effective address calculation takes place in this process depending on the 
    -- selected addressing mode.
    -- The PC address (PC_I) used for the address calculation points to the first
    -- extension word used.
    variable ABS_ADDRESS        : std_logic_vector(31 downto 0);
    variable ADR_EFF_VAR        : std_logic_vector(31 downto 0);
    variable ADR_EFF_TMP        : std_logic_vector(31 downto 0);
    variable ADR_MUX            : std_logic_vector(31 downto 0);
    variable AIDX_V             : std_logic_vector(31 downto 0); -- [AX1]
    variable BASE_DISPL         : std_logic_vector(31 downto 0);
    variable I_S_IS             : std_logic_vector(3 downto 0); 
    variable INDEX              : std_logic_vector(31 downto 0) := x"00000000";    
    variable INDEX_SCALED       : std_logic_vector(31 downto 0);
    variable SCALE_V            : std_logic_vector(1 downto 0); -- [F93]
    variable MEM_ADR            : std_logic_vector(31 downto 0);
    variable OUTER_DISPL        : std_logic_vector(31 downto 0);
    variable PCVAR              : std_logic_vector(31 downto 0);
    variable PCBASE             : std_logic_vector(31 downto 0); -- F19/U2: suppressible PC base.
    variable WB_DELAY           : boolean := false; -- [P5f] moved from P_IN_USE
    -- [AX2] EA from the process variables (INDEX_SCALED, BASE_DISPL, ...). Called inside the
    -- clocked region so ADR_EFF_I captures the INDEX just assigned on this edge (GHDL already
    -- did that via the combinational ADR_EFF_VAR between two clocked ifs; Gowin synthesised
    -- those variables as registers, so ADR_EFF_I got last clock's index).
    procedure CALC_EA is
    begin
        I_S_IS := I_S & I_IS;
        PCVAR := PC_I + PC_EW_OFFSET;
        if ADR_MODE = "110" and F_E = '1' and B_S = '1' then
            ADR_MUX := x"00000000";
        elsif ADR_MODE = "111" and AMODE_SEL = "011" and F_E = '1' and B_S = '1' then
            ADR_MUX := x"00000000";
        elsif USE_DREG = '1' then
            ADR_MUX := AR_IN_1;
        else
            case AR_PNTR_1 is
                when 7 =>
                    if MBIT = '0' and ISP_EARLY = '1' then -- [EXC1] Also INIT->BUILD_STACK from user mode (SBIT becomes 1 on this edge)
                        ADR_MUX := ISP_M4;
                    elsif SBIT = '1' and MBIT = '0' then
                        ADR_MUX := ISP_REG;
                    elsif SBIT = '1' then
                        ADR_MUX := MSP_REG;
                    else
                        ADR_MUX := USP_REG;
                    end if;
                when others => ADR_MUX := AR(AR_PNTR_1);
            end case;
        end if;
        case ADR_MODE is
            when "010" | "011" | "100" =>
                ADR_EFF_VAR := ADR_MUX;
            when "101" =>
                ADR_EFF_VAR := ADR_MUX + BASE_DISPL;
            when "110" =>
                if F_E = '0' then
                    ADR_EFF_VAR := ADR_MUX + BASE_DISPL + INDEX_SCALED;
                else
                    case I_S_IS is
                        when "0000" =>
                            ADR_EFF_VAR := ADR_MUX + BASE_DISPL + INDEX_SCALED;
                        when "1000" =>
                            ADR_EFF_VAR := ADR_MUX + BASE_DISPL;
                        when "0001" | "0010" | "0011" =>
                            if FETCH_MEM_ADR = '1' then
                                ADR_EFF_VAR := ADR_MUX + BASE_DISPL + INDEX_SCALED;
                            else
                                ADR_EFF_VAR := MEM_ADR + OUTER_DISPL;
                            end if;
                        when "0101" | "0110" | "0111" =>
                            if FETCH_MEM_ADR = '1' then
                                ADR_EFF_VAR := ADR_MUX + BASE_DISPL;
                            else
                                ADR_EFF_VAR := MEM_ADR + INDEX_SCALED + OUTER_DISPL;
                            end if;
                        when "1001" | "1010" | "1011" =>
                            if FETCH_MEM_ADR = '1' then
                                ADR_EFF_VAR := ADR_MUX + BASE_DISPL;
                            else
                                ADR_EFF_VAR := MEM_ADR + OUTER_DISPL;
                            end if;
                        when others =>
                            ADR_EFF_VAR := (others => '-');
                    end case;
                end if;
            when "111" =>
                case AMODE_SEL is
                    when "000" | "001" =>
                        ADR_EFF_VAR := ABS_ADDRESS;
                    when "010" =>
                        ADR_EFF_VAR := PCVAR + BASE_DISPL;
                    when "011" =>
                        if F_E = '1' and B_S = '1' then
                            PCBASE := x"00000000";
                        else
                            PCBASE := PCVAR;
                        end if;
                        if F_E = '0' then
                            ADR_EFF_VAR := PCVAR + BASE_DISPL + INDEX_SCALED;
                        else
                            case I_S_IS is
                                when "0000" =>
                                    ADR_EFF_VAR := PCBASE + BASE_DISPL + INDEX_SCALED;
                                when "1000" =>
                                    ADR_EFF_VAR := PCBASE + BASE_DISPL;
                                when "0001" | "0010" | "0011" =>
                                    if FETCH_MEM_ADR = '1' then
                                        ADR_EFF_VAR := PCBASE + BASE_DISPL + INDEX_SCALED;
                                    else
                                        ADR_EFF_VAR := MEM_ADR + OUTER_DISPL;
                                    end if;
                                when "0101" | "0110" | "0111" =>
                                    if FETCH_MEM_ADR = '1' then
                                        ADR_EFF_VAR := PCBASE + BASE_DISPL;
                                    else
                                        ADR_EFF_VAR := MEM_ADR + INDEX_SCALED + OUTER_DISPL;
                                    end if;
                                when "1001" | "1010" | "1011" =>
                                    if FETCH_MEM_ADR = '1' then
                                        ADR_EFF_VAR := PCBASE + BASE_DISPL;
                                    else
                                        ADR_EFF_VAR := MEM_ADR + OUTER_DISPL;
                                    end if;
                                when others =>
                                    ADR_EFF_VAR := (others => '-');
                            end case;
                        end if;
                    when others =>
                        ADR_EFF_VAR := (others => '-');
                end case;
            when others =>
                ADR_EFF_VAR := (others => '-');
        end case;
    end procedure;
    begin
        I_S_IS := I_S & I_IS;        
        PCVAR := PC_I + PC_EW_OFFSET; -- This is the address of the extension word.

        if CLK = '1' and CLK' event then
            -- This logic selects the INDEX from one of the data registers or from one of 
            -- the address registers. Furthermore the index needs to be sign extended from 
            -- 8 bit to 32 bit or from 16 bit to 32 bit dependent on the address mode.
            -- In case of a long word operation, no extension is required. The index is 
            -- multiplied by 1, 2, 4 or 8.
            if STORE_ADR_FORMAT = '1' and EXT_WORD(15) = '0' and EXT_WORD(11) = '1' then
                INDEX := INDEX_LIVE_EXT; -- [F157c] Long index Dn (not DR read port 1).
            elsif STORE_ADR_FORMAT = '1' and EXT_WORD(15) = '0' then
                for i in 31 downto 16 loop
                    INDEX(i) := INDEX_LIVE_EXT(15);
                end loop;
                INDEX(15 downto 0) := INDEX_LIVE_EXT(15 downto 0); -- [F157c] Sign-extended index Dn.
            elsif STORE_ADR_FORMAT = '1' and EXT_WORD(11) = '1' then -- Long address register.
                if EXT_WORD(14 downto 12) = "111" and SBIT = '1' and MBIT = '1' then
                    INDEX := MSP_REG;
                elsif EXT_WORD(14 downto 12) = "111" and SBIT = '1' and MBIT = '0' then
                    INDEX := ISP_REG;
                elsif EXT_WORD(14 downto 12) = "111" and SBIT = '0' then
                    INDEX := USP_REG;
                else
                    INDEX :=  AR(conv_integer(EXT_WORD(14 downto 12)));
                end if;
            elsif STORE_ADR_FORMAT = '1' then -- Sign extended address register;
                if EXT_WORD(14 downto 12) = "111" and SBIT = '1' and MBIT = '1' then
                    for i in 31 downto 16 loop
                        INDEX(i) := MSP_REG(15);
                    end loop;
                    INDEX(15 downto 0) := MSP_REG(15 downto 0);
                elsif EXT_WORD(14 downto 12) = "111" and SBIT = '1' and MBIT = '0' then
                    for i in 31 downto 16 loop
                        INDEX(i) := ISP_REG(15);
                    end loop;
                    INDEX(15 downto 0) := ISP_REG(15 downto 0);
                elsif EXT_WORD(14 downto 12) = "111" and SBIT = '0' then
                    for i in 31 downto 16 loop
                        INDEX(i) := USP_REG(15);
                    end loop;
                    INDEX(15 downto 0) := USP_REG(15 downto 0);
                else
                    for i in 31 downto 16 loop
                        INDEX(i) := AR(conv_integer(EXT_WORD(14 downto 12)))(15);
                    end loop;
                    INDEX(15 downto 0) := AR(conv_integer(EXT_WORD(14 downto 12)))(15 downto 0);
                end if;
            elsif IDX_TRK = '1' and IDX_A = '1' then -- [AX1] forward the An write-back into INDEX.
                if IDX_N = "111" and SBIT = '1' and MBIT = '1' then AIDX_V := MSP_REG;
                elsif IDX_N = "111" and SBIT = '1' then AIDX_V := ISP_REG;
                elsif IDX_N = "111" then AIDX_V := USP_REG;
                else AIDX_V := AR(conv_integer(IDX_N)); end if;
                if IDX_L = '1' then INDEX := AIDX_V;
                else
                    for i in 31 downto 16 loop
                        INDEX(i) := AIDX_V(15);
                    end loop;
                    INDEX(15 downto 0) := AIDX_V(15 downto 0);
                end if;
            elsif IDX_TRK = '1' and IDX_L = '1' then -- [F97] forward the Dn write-back into INDEX.
                INDEX := INDEX_LIVE_TRK;
            elsif IDX_TRK = '1' then
                for i in 31 downto 16 loop
                    INDEX(i) := INDEX_LIVE_TRK(15);
                end loop;
                INDEX(15 downto 0) := INDEX_LIVE_TRK(15 downto 0);
            end if;
            INDEX_S <= INDEX; -- [F100]
            -- [F97] Track while the previous instruction's write-back of the index Dn is pending, plus one
            -- clock to take the written value.
            if RESET = '1' then
                IDX_TRK <= '0';
            elsif STORE_ADR_FORMAT = '1' then
                IDX_N <= EXT_WORD(14 downto 12);
                IDX_L <= EXT_WORD(11);
                IDX_A <= EXT_WORD(15);
                if EXT_WORD(15) = '0' and INDEX_PEND = '1' then IDX_TRK <= '1';
                elsif EXT_WORD(15) = '1' and AIDX_PEND = '1' then IDX_TRK <= '1'; -- [AX1]
                else IDX_TRK <= '0'; end if;
            elsif (IDX_A = '0' and INDEX_PEND = '0') or (IDX_A = '1' and AIDX_PEND = '0') then
                IDX_TRK <= '0';
            end if;
            --
            -- [F93] at the STORE_ADR_FORMAT edge the SCALE signal still holds the previous brief word's scale
            -- (it is latched at this same edge in ADR_FORMAT), so take it from EXT_WORD here. Board: clr.l/clr.w
            -- (0,An,Dn*4)/(0,An,Dn*2) pairs in MiNT used each other's scale -> page map overwritten.
            if STORE_ADR_FORMAT = '1' then SCALE_V := EXT_WORD(10 downto 9); else SCALE_V := SCALE; end if;
            case SCALE_V is
                when "00" => INDEX_SCALED := INDEX; -- Multiple by 1.
                when "01" => INDEX_SCALED := INDEX(30 downto 0) & '0'; -- Multiple by 2.
                when "10" => INDEX_SCALED := INDEX(29 downto 0) & "00"; -- Multiple by 4.
                when others => INDEX_SCALED := INDEX(28 downto 0) & "000"; -- Multiple by 8.
            end case;
            --
            -- Register for memory indirect addressing modes.
            if STORE_MEM_ADR = '1' then
                MEM_ADR := AR_IN_1;
            end if;
            --
            -- The displacement needs to be sign extended from 8 bit to 32, from 16 bit to 32 bit or 
            -- not extended dependent on the address mode.
            if RESET = '1' then
                BASE_DISPL := (others => '0'); -- Null base displacement.
            elsif STORE_ADR_FORMAT = '1' and EXT_WORD(8) = '1' and EXT_WORD(5 downto 4) = "01" then
                BASE_DISPL := (others => '0'); -- Null base displacement.
            elsif STORE_ADR_FORMAT = '1' and EXT_WORD(8) = '0' then
                for i in 31 downto 8 loop
                    BASE_DISPL(i) := EXT_WORD(7);
                end loop;
                BASE_DISPL(7 downto 0) := EXT_WORD(7 downto 0);
            elsif STORE_D16 = '1' then
                for i in 31 downto 16 loop
                    BASE_DISPL(i) := EXT_WORD(15);
                end loop;
                BASE_DISPL(15 downto 0) := EXT_WORD;
            elsif STORE_D32_LO = '1' then
                if BD_SIZE = "10" then -- Word displacement.
                    for i in 31 downto 16 loop
                        BASE_DISPL(i) := EXT_WORD(15);
                    end loop;
                end if;
                BASE_DISPL(15 downto 0) := EXT_WORD;
            elsif STORE_D32_HI = '1' then
                BASE_DISPL(31 downto 16) := EXT_WORD;
            elsif STORE_DISPL = '1' then
                BASE_DISPL := DISPLACEMENT;
            end if;
            --
            -- The outer displacement may be NULL, WORD or LONG.
            if STORE_ADR_FORMAT = '1' and EXT_WORD(8) = '1' and EXT_WORD(1 downto 0) = "01" then
                OUTER_DISPL := (others => '0'); -- Null outer displacement.
            elsif STORE_OD_LO = '1' then
                if I_IS(1 downto 0) = "10" then
                    for i in 31 downto 16 loop
                        OUTER_DISPL(i) := EXT_WORD(15);
                    end loop;
                end if;
                OUTER_DISPL(15 downto 0) := EXT_WORD;
            elsif STORE_OD_HI = '1' then
                OUTER_DISPL(31 downto 16) := EXT_WORD;
            end if;
            --
            if STORE_ABS_LO = '1' then
                if AMODE_SEL = "000" then
                    for i in 31 downto 16 loop
                        ABS_ADDRESS(i) := EXT_WORD(15);
                    end loop;
                end if;
                ABS_ADDRESS(15 downto 0) := EXT_WORD;
            elsif STORE_ABS_HI = '1' then
                ABS_ADDRESS(31 downto 16) := EXT_WORD;
            end if;
            -- [AX2] Latch ADR_EFF_I from the INDEX / BASE_DISPL / ... just assigned above.
            -- Leaving this assignment in a second clocked if after combinational ADR_EFF_VAR
            -- made Gowin capture f(INDEX_reg) = the previous clock's index. TOS 4.04 fm_strbrk
            -- moveaw d6,a1 / move.b (0,a0,a1.l),d0 then read palstr[curr_id-1], so '|' and ']'
            -- looked like '||' / ']]' (board + Gowin post-synthesis netlist; GHDL RTL passed).
            CALC_EA;
            if RESTORE_ISP_PC = '1' then
                ADR_EFF_I <= ADR_OFFSET;
            elsif STORE_AEFF = '1' then
                ADR_EFF_I <= ADR_EFF_TMP + ADR_OFFSET;
            else
                ADR_EFF_I <= ADR_EFF_VAR + ADR_OFFSET;
                ADR_EFF_TMP := ADR_EFF_VAR;
            end if;
            if RESET = '1' or UNMARK = '1' then
                ADR_WB(32) <= '0';
                WB_DELAY := false;
            elsif ADR_FAST_P2 = '1' then
                ADR_WB <= '1' & ADR_EFF_VAR; -- [P5f] MOVE PHASE2 fast path
                WB_DELAY := false;
            elsif ADR_FAST_MVF = '1' then
                ADR_WB <= '1' & AR_OUT_2_I; -- [F173b] MOVE <mem>,(An) / [P5f] ADDX/SUBX
                WB_DELAY := false;
            elsif ADR_FAST_RMW = '1' then
                ADR_WB <= '1' & ADR_EFF_I; -- [P4] RMW <mem>
                WB_DELAY := false;
            elsif ADR_MARK_USED = '1' and ADR_FAST_MV = '1' then
                ADR_WB <= '1' & ADR_EFF_NXT; -- [F171] MOVE (An)/(An)+
                WB_DELAY := false;
            elsif ADR_MARK_USED = '1' and ADR_FAST = '1' then
                ADR_WB <= '1' & ADR_EFF_I; -- [F3] MOVEM
                WB_DELAY := false;
            elsif ADR_MARK_USED = '1' then
                WB_DELAY := true; -- One clock cycle address calculation delay.
            elsif WB_DELAY = true then
                ADR_WB <= '1' & ADR_EFF_I;
                WB_DELAY := false;
            end if;
        end if;

        -- F16/H23: base suppression was gated on FETCH_MEM_ADR, true only in
        -- FETCH_STATE = FETCH_MEMADR (control.vhd:492), a state entered ONLY
        -- when the extension word requests memory indirection (:1898/:1961).
        -- For a plain full-format EA with I/IS=000 the BS bit was decoded and
        -- then never acted on, so the base register was added regardless.
        -- Measured: A0=$9100 + bd=$9120 + Xn*2=$10 = $12230, where the manual
        -- requires $9130. The B_S and F_E terms already confine this to the
        -- suppressed case, so unsuppressed paths are untouched.
        --
        -- CORRECTION (F19/H27): this arm covers the An path ONLY. The second
        -- arm below, for ADR_MODE="111" / AMODE_SEL="011", is DEAD CODE -- the
        -- PC-relative EA is computed from PCVAR and NEVER READS ADR_MUX, so
        -- zeroing ADR_MUX there has no effect and never did, before or after
        -- F16. It is retained only because removing it is an unvectored change
        -- to shipped, silicon-confirmed code. PC-relative base suppression is
        -- handled by PCBASE in the "111" arm; see F19.
        if ADR_MODE = "110" and F_E = '1' and B_S = '1' then
            ADR_MUX := x"00000000"; -- Base register suppress (An path).
        elsif ADR_MODE = "111" and AMODE_SEL = "011" and F_E = '1' and B_S = '1' then
            ADR_MUX := x"00000000"; -- DEAD CODE: PC path uses PCBASE, not ADR_MUX.
        elsif USE_DREG = '1' then
            ADR_MUX := AR_IN_1;
        else
            case AR_PNTR_1 is
                when 7 =>
                    if MBIT = '0' and ISP_EARLY = '1' then -- [EXC1] Also INIT->BUILD_STACK from user mode (SBIT becomes 1 on this edge)
                        -- [XT1] BUILD_STACK DATA_RDY clock: the ISP steps by 4 at this edge; the registered effective
                        -- address takes the stepped value from ISP_M4 (a register: no subtractor in this path).
                        -- ISP_REG has not changed for the whole stack bus cycle, so ISP_M4 = ISP_REG - 4 here.
                        ADR_MUX := ISP_M4;
                    elsif SBIT = '1' and MBIT = '0' then
                        ADR_MUX := ISP_REG;
                    elsif SBIT = '1' then
                        ADR_MUX := MSP_REG;
                    else
                        ADR_MUX := USP_REG;
                    end if;
                when others => ADR_MUX := AR(AR_PNTR_1);
            end case;
        end if;

        case ADR_MODE is
            -- when "000" | "001" => Direct address modes: no effective address required.
            when "010" | "011" | "100" =>
                ADR_EFF_VAR := ADR_MUX; -- (An), (An)+, -(An). 
            when "101" => -- Address register indirect with offset. Assembler syntax: (d16,An).
                ADR_EFF_VAR := ADR_MUX + BASE_DISPL; -- (d16,An).
            when "110" =>
                if F_E = '0' then -- Brief extension word.
                    ADR_EFF_VAR := ADR_MUX + BASE_DISPL + INDEX_SCALED; -- (d8, An, Xn, SIZE*SCALE). 
                else -- Full extension word.
                    case I_S_IS is
                        when "0000" => -- No memory indirect action.
                            ADR_EFF_VAR := ADR_MUX + BASE_DISPL + INDEX_SCALED; -- (bd, An, Xn, SIZE*SCALE).
                        -- F17/H24: "1000" is I_S = 1, the INDEX SUPPRESSED
                        -- full-format case with no memory indirection. It
                        -- shared the arm above and so added INDEX_SCALED
                        -- anyway. Measured: A0=$9100 + bd=4 + Xn*1=8 gave
                        -- $910C where the manual requires $9104. The suppressed
                        -- index INDIRECT variants ("1001"/"1010"/"1011") were
                        -- already correct below, which is why only the plain
                        -- case failed.
                        when "1000" => -- Index suppressed, no memory indirect.
                            ADR_EFF_VAR := ADR_MUX + BASE_DISPL; -- (bd, An).
                        when "0001" | "0010" | "0011" => -- Memory indirect preindexed.
                            if FETCH_MEM_ADR = '1' then
                                ADR_EFF_VAR := ADR_MUX + BASE_DISPL + INDEX_SCALED;
                            else
                                ADR_EFF_VAR := MEM_ADR + OUTER_DISPL;
                            end if;
                        when "0101" | "0110" | "0111" => -- Memory indirect postindexed.
                            if FETCH_MEM_ADR = '1' then
                                ADR_EFF_VAR := ADR_MUX + BASE_DISPL;
                            else
                                ADR_EFF_VAR := MEM_ADR + INDEX_SCALED + OUTER_DISPL;
                            end if;
                        when "1001" | "1010" | "1011" => -- Memory indirect.
                            if FETCH_MEM_ADR = '1' then
                                ADR_EFF_VAR := ADR_MUX + BASE_DISPL;
                            else
                                ADR_EFF_VAR := MEM_ADR + OUTER_DISPL;
                            end if;
                        when others =>
                            ADR_EFF_VAR := (others => '-'); -- Reserved, don't care.
                    end case;
                end if;
            when "111" =>
                case AMODE_SEL is
                    when "000" | "001" =>
                        ADR_EFF_VAR := ABS_ADDRESS;
                    when "010" => -- (d16, PC).
                        ADR_EFF_VAR := PCVAR + BASE_DISPL;
                    when "011" =>
                        -- F19/U2: the PC arm computes from PCVAR directly and
                        -- never reads ADR_MUX, so F16's ADR_MUX zeroing for
                        -- AMODE_SEL="011" was DEAD CODE and BS had no effect on
                        -- PC-relative forms. PCBASE is the suppressible base.
                        -- Measured: BS=1 with bd=$9120, Xn*2=$10 read $00000000
                        -- instead of the $9130 marker.
                        if F_E = '1' and B_S = '1' then
                            PCBASE := x"00000000";
                        else
                            PCBASE := PCVAR;
                        end if;
                        if F_E = '0' then -- Brief extension word.
                            -- Assembler syntax: (d8,PC,Xn.SIZE*SCALE).
                            ADR_EFF_VAR := PCVAR + BASE_DISPL + INDEX_SCALED; -- (d8, PC, Xn, SIZE*SCALE).
                        else -- Full extension word.
                            case I_S_IS is
                                when "0000" => -- No memory indirect action.
                                    ADR_EFF_VAR := PCBASE + BASE_DISPL + INDEX_SCALED; -- (bd, PC, Xn, SIZE*SCALE).
                                -- F20/U1: "1000" is IS=1, index suppressed. It
                                -- shared the arm above and added INDEX_SCALED
                                -- anyway -- the same defect F17 fixed on the An
                                -- path, left behind on the PC path. Measured:
                                -- the read landed 8 bytes on, exactly d2*scale.
                                when "1000" => -- Index suppressed, no memory indirect.
                                    ADR_EFF_VAR := PCBASE + BASE_DISPL; -- (bd, PC).
                                when "0001" | "0010" | "0011" => -- Memory indirect preindexed.
                                    if FETCH_MEM_ADR = '1' then
                                        ADR_EFF_VAR := PCBASE + BASE_DISPL + INDEX_SCALED;
                                    else
                                        ADR_EFF_VAR := MEM_ADR + OUTER_DISPL;
                                    end if;
                                when "0101" | "0110" | "0111" => -- Memory indirect postindexed.
                                    if FETCH_MEM_ADR = '1' then
                                        ADR_EFF_VAR := PCBASE + BASE_DISPL;
                                    else
                                        ADR_EFF_VAR := MEM_ADR + INDEX_SCALED + OUTER_DISPL;
                                    end if;
                                when "1001" | "1010" | "1011" => -- Memory indirect.
                                    if FETCH_MEM_ADR = '1' then
                                        ADR_EFF_VAR := PCBASE + BASE_DISPL;
                                    else
                                        ADR_EFF_VAR := MEM_ADR + OUTER_DISPL;
                                    end if;
                                when others =>
                                    ADR_EFF_VAR := (others => '-'); -- Reserved, don't care.
                            end case;
                        end if;
                    when others =>
                        ADR_EFF_VAR := (others => '-'); -- Don't care, while not used.
                end case;
            when others =>
                ADR_EFF_VAR := (others => '-'); -- Result not required.
        end case;
        --
        ADR_EFF_NXT <= ADR_EFF_VAR + ADR_OFFSET; -- [F171]
        -- [AX2] ADR_EFF_I is loaded in the clocked region above, from the just-updated INDEX.
    end process ADDRESS_MODES;

    ADR_EFF <= ADR_EFF_I;

    IDX_DBG: process -- [F100]
    begin
        wait until CLK = '1' and CLK' event;
        if STORE_ADR_FORMAT = '1' and EXT_WORD(15) = '0' and PC_I = DB_TARGET then
            DB_ST <= 1; DB_CNT <= DB_CNT + '1'; DB_PC <= PC_I;
            DB_IN <= INDEX_IN; DB_LIVE0 <= INDEX_LIVE;
            DB_FL <= "0000000" & to_stdulogic(INDEX_PEND);
            DB_TRK <= x"00";
        elsif DB_ST /= 0 then
            DB_ST <= (DB_ST + 1) mod 8;
            DB_FL(DB_ST) <= to_stdulogic(INDEX_PEND);
            DB_TRK(DB_ST) <= to_stdulogic(IDX_TRK);
            if DB_ST = 2 then DB_IDX2 <= INDEX_S; end if;
            if DB_ST = 6 then DB_IDX6 <= INDEX_S; DB_LIVE6 <= INDEX_LIVE; DB_EA6 <= ADR_EFF_I; end if;
        end if;
    end process IDX_DBG;
    -- cmd10 bytes 0..14: IN, LIVE0, FL, CNT, TRK, IDX2 ; cmd11 bytes 0..14: IDX6, LIVE6, EA6, PC(23:0)
    DBG_IDX <= DB_IN & DB_LIVE0 & DB_FL & DB_CNT & DB_TRK & DB_IDX2 & DB_IDX6 & DB_LIVE6 & DB_EA6 & DB_PC(23 downto 0);
    ADR_EFF_WB <= ADR_WB(31 downto 0);
    
    -- Data outputs:
    AR_OUT_1_I <= ISP_REG when ISP_RD = '1' else
                  MSP_REG when MSP_RD = '1' else
                  USP_REG when USP_RD = '1' else
                  AR(AR_PNTR_1) when AR_PNTR_1 < 7 else 
                  MSP_REG when SBIT = '1' and MBIT = '1' else
                  ISP_REG when SBIT = '1' and MBIT = '0' else USP_REG;

    CP_ROUT <= AR(conv_integer(CP_RSEL)) when CP_RSEL /= "111" else -- [CP] A7 = active stack pointer.
               MSP_REG when SBIT = '1' and MBIT = '1' else
               ISP_REG when SBIT = '1' else USP_REG;
    AR_OUT_2_I <= AR(AR_PNTR_2) when AR_PNTR_2 < 7 else 
                  MSP_REG when SBIT = '1' and MBIT = '1' else
                  ISP_REG when SBIT = '1' and MBIT = '0' else USP_REG;

    PC <= PC_I;

    PROGRAM_COUNTER: process
    -- Note: PC_LOAD and PC_ADD_DISPL must be highest
    -- prioritized. The reason is that in case of jumps
    -- or branches the Ipipe is flushed in connection
    -- with PC_INC. In such cases PC_LOAD or PC_ADD_DISPL
    -- are asserted simultaneously with PC_INC.
    begin
        wait until CLK = '1' and CLK' event;
        if STORE_ABS_HI = '1' then
            ABS_HI_Q <= EXT_WORD; -- [P5g]
        end if;
        if RESET = '1' then
            PC_I <= (others => '0');
        elsif PC_LOAD_ABSL = '1' then
            PC_I <= ABS_HI_Q & EXT_WORD; -- [P5g] JMP (xxx).L skip INIT_EXEC_WB
        elsif PC_LOAD = '1' then
            PC_I <= AR_IN_1;
        elsif PC_ADD_DISPL = '1' then
            PC_I <= PC_I + DISPLACEMENT;
        elsif PC_RESTORE = '1' then
            PC_I <= AR_IN_1; -- Keep prioritization!
        elsif PC_INC = '1' then
            PC_I <= PC_I + PC_OFFSET;
        end if;
    end process PROGRAM_COUNTER;

    -- [AUD5] Shared stack pointer adders. Every use below is under SBIT/MBIT conditions that pick exactly
    -- the register the shared operand selects, so each assignment gets the same value as before.
    SP_ACT <= MSP_REG when SBIT = '1' and MBIT = '1' else ISP_REG when SBIT = '1' else USP_REG;
    SP_STEP <= x"00000004" when OP_SIZE = LONG else x"00000002";
    SP_INC <= SP_ACT + SP_STEP;                       -- AR_INC on A7: active SP
    SP_MI <= MSP_REG when MBIT = '1' else ISP_REG;
    SP_DEC_MI <= SP_MI - SP_STEP;                     -- ISP_DEC / AR_DEC on MSP or ISP (by MBIT only)
    SP_DEC_U <= USP_REG - SP_STEP;                    -- AR_DEC on USP
    SP_DISP <= SP_ACT + DISPLACEMENT;                 -- RTD / SP_ADD_DISPL on the active SP
    SP_DISP4 <= SP_ACT + DISPLACEMENT + "100";

    STACK_POINTERS: process
    -- The registers are modeled in a way
    -- that write and simultaneously increment
    -- decrement and others are possible for
    -- different registers.
    begin
        wait until CLK = '1' and CLK' event;

        -- [CP] Sequencer write of A7 (active SP), lowest priority: every later assignment below wins.
        if CP_WR = '1' and CP_WSEL = "111" then
            if SBIT = '1' and MBIT = '1' then MSP_REG <= CP_WDATA;
            elsif SBIT = '1' then ISP_REG <= CP_WDATA;
            else USP_REG <= CP_WDATA; end if;
        end if;

        ---------------------------------------- MSP section ----------------------------------------
        if RESET = '1' then
            MSP_REG <= (others => '0');
        elsif AR_WR_1 = '1' and AR_PNTR_WB_1 = 7 and MSBIT = "11" then
            MSP_REG <= AR_IN_1; -- Always written long.
        end if;
        
        if AR_INC = '1' and AR_PNTR_1 = 7 and SBIT = '1' and MBIT = '1' then
            MSP_REG <= SP_INC; -- [AUD5]
        end if;
        
        if (ISP_DEC = '1' and MBIT = '1') or (AR_DEC = '1' and AR_PNTR_1 = 7 and SBIT = '1' and MBIT = '1') then -- F8/H14: master-stack build decrement.
            MSP_REG <= SP_DEC_MI; -- [AUD5]        
        end if;

        if MSP_WR = '1' then
            MSP_REG <= AR_IN_1;
        elsif SP_ADD_DISPL = '1' and AR_INC = '1' and SBIT = '1' and MBIT = '1' then
            MSP_REG <= SP_DISP4; -- [AUD5] -- Used for RTD. 
        elsif SP_ADD_DISPL = '1' and SBIT = '1' and MBIT = '1' then
            MSP_REG <= SP_DISP; -- [AUD5] 
        end if;

        ---------------------------------------- ISP section ----------------------------------------
        -- [COLD] One chain.  Four separate ifs all wrote ISP_REG;
        -- GHDL last-assignment-wins, Gowin need not.  ISP_WR (reset
        -- SSP fetch) is highest so RESTORE_ISP cannot lose to RESET
        -- or a same-cycle DEC.
        if ISP_WR = '1' then
            ISP_REG <= AR_IN_1;
        elsif AR_WR_1 = '1' and AR_PNTR_WB_1 = 7 and MSBIT = "01" then
            ISP_REG <= AR_IN_1;
        elsif RESET = '1' then
            ISP_REG <= (others => '0');
        elsif SP_ADD_DISPL = '1' and AR_INC = '1' and SBIT = '1' and MBIT = '0' then
            ISP_REG <= SP_DISP4; -- [AUD5] -- Used for RTD (must precede AR_INC-only branch).
        elsif AR_INC = '1' and AR_PNTR_1 = 7 and SBIT = '1' and MBIT = '0' then
            ISP_REG <= SP_INC; -- [AUD5]
        elsif (ISP_DEC = '1' and MBIT = '0') or (AR_DEC = '1' and AR_PNTR_1 = 7 and SBIT = '1' and MBIT = '0') then
            ISP_REG <= SP_DEC_MI; -- [AUD5]
        elsif SP_ADD_DISPL = '1' and SBIT = '1' and MBIT = '0' then
            ISP_REG <= SP_DISP; -- [AUD5]
        end if;

        ISP_M4 <= ISP_REG - "100"; -- [XT1]

        ---------------------------------------- USP section ----------------------------------------
        if RESET = '1' then
            USP_REG <= (others => '0');
        elsif AR_WR_1 = '1' and AR_PNTR_WB_1 = 7 and MSBIT(0) = '0' then
            USP_REG <= AR_IN_1; -- Always written long.
        end if;
        
        if AR_INC = '1' and AR_PNTR_1 = 7 and SBIT = '0' then
            USP_REG <= SP_INC; -- [AUD5]
        end if;
        
        if AR_DEC = '1' and AR_PNTR_1 = 7 and SBIT = '0' then
            USP_REG <= SP_DEC_U; -- [AUD5]
        end if;
        
        if USP_WR = '1' then
            USP_REG <= AR_IN_1;
        elsif SP_ADD_DISPL = '1' and AR_INC = '1' and SBIT = '0' then
            USP_REG <= SP_DISP4; -- [AUD5] -- Used for RTD. 
        elsif SP_ADD_DISPL = '1' and SBIT = '0' then
            USP_REG <= SP_DISP; -- [AUD5] 
        end if;

        if AR_WR_2 = '1' and AR_PNTR_WB_2 = 7 and MSBIT = "11" then
            MSP_REG <= AR_IN_2; -- Used for EXG and UNLK.
        elsif AR_WR_2 = '1' and AR_PNTR_WB_2 = 7 and MSBIT = "01" then
            ISP_REG <= AR_IN_2; -- Used for EXG and UNLK.
        elsif AR_WR_2 = '1' and AR_PNTR_WB_2 = 7 then
            USP_REG <= AR_IN_2; -- Used for EXG and UNLK.
        end if;
        if MV_RESTORE = '1' and MV_VALID = '1' and MV_PNTR = 7 then
            USP_REG <= MV_SNAP; -- [F126]
        end if;
    end process STACK_POINTERS;

    -- [AUD2] Shared post-increment / pre-decrement adder for A0-A6.
    AR_P1_CUR <= AR(AR_PNTR_1) when AR_PNTR_1 < 7 else AR(0);
    AR_P1_DELTA <= x"FFFFFFFF" when AR_DEC = '1' and OP_SIZE = BYTE else
                   x"FFFFFFFE" when AR_DEC = '1' and OP_SIZE = WORD else
                   x"FFFFFFFC" when AR_DEC = '1' else
                   x"00000001" when OP_SIZE = BYTE else
                   x"00000002" when OP_SIZE = WORD else x"00000004";
    AR_P1_STEP <= AR_P1_CUR + AR_P1_DELTA;

    ADDRESS_REGISTERS: process
    -- The registers are modeled in a way
    -- that write and simultaneously increment
    -- decrement and others are possible for
    -- different registers.
    begin
        -- 
        wait until CLK = '1' and CLK' event;

        if RESET = '1' then
            AR <= (others => (Others => '0'));
        end if;
        if CP_WR = '1' and CP_WSEL /= "111" then -- [CP] lowest priority.
            AR(conv_integer(CP_WSEL)) <= CP_WDATA;
        end if;
        
        if AR_WR_1 = '1' and AR_PNTR_WB_1 < 7 then
            AR(AR_PNTR_WB_1) <= AR_IN_1; -- Always written long.
        end if;
        
        -- [AUD2] One shared +/- 1/2/4 adder on AR(AR_PNTR_1) instead of one per register (DEC wins, as before).
        if (AR_INC = '1' or AR_DEC = '1') and AR_PNTR_1 < 7 then
            AR(AR_PNTR_1) <= AR_P1_STEP;
        end if;        

        if AR_WR_2 = '1' and AR_PNTR_WB_2 < 7 then
            AR(AR_PNTR_WB_2) <= AR_IN_2; -- Used for EXG and UNLK.
        end if;
        if AQ_WR = '1' and AQ_SEL /= "111" then -- [P139] Write-acknowledge clock of a previous write: no other writer.
            AR(AQ_IDX) <= AQ_SUM;
        end if;
        if MV_RESTORE = '1' and MV_VALID = '1' and MV_PNTR < 7 then
            AR(MV_PNTR) <= MV_SNAP; -- [F126]
        end if;
    end process ADDRESS_REGISTERS;

    MV_SNAPSHOT: process -- [F126]
    begin
        wait until CLK = '1' and CLK' event;
        if MV_SAVE = '1' then
            MV_PNTR <= AR_PNTR_1;
            if SBIT = '0' or AR_PNTR_1 < 7 then MV_VALID <= '1'; else MV_VALID <= '0'; end if; -- [F176] A0-A6 safe in supv too
            if AR_PNTR_1 = 7 then
                MV_SNAP <= USP_REG;
            else
                MV_SNAP <= AR(AR_PNTR_1);
            end if;
        end if;
    end process MV_SNAPSHOT;

    FCODES: process
    -- These flip flops provide the alternate function
    -- code registers.
    variable SFC_REG : std_logic_vector(2 downto 0);
    variable DFC_REG : std_logic_vector(2 downto 0);
    begin
        wait until CLK = '1' and CLK' event;
        if DFC_WR = '1' then
            DFC_REG := AR_IN_1(2 downto 0);
        end if;
        --
        if SFC_WR = '1' then
            SFC_REG := AR_IN_1(2 downto 0);
        end if;
        --
        DFC <= DFC_REG;
        SFC <= SFC_REG;
    end process FCODES;
end BEHAVIOR;