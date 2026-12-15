------------------------------------------------------------------------
---- WF68K30L IP Core: coprocessor interface sequencer (CPSEQ).     ----
---- FalconFPGA Phase 2 (BLI-112), SPDX: GPL-2.0-or-later as core.   ----
----                                                                ----
---- The MC68030 runs the M68000 coprocessor interface (MC68030UM   ----
---- ch. 10) in microcode. This unit plays that part for CpID 1     ----
---- (the MC68882 FPU): it is a third bus master next to the        ----
---- control unit and the exception handler. Every coprocessor      ----
---- interface register (CIR) access is a real CPU-space bus cycle  ----
---- (FC = 7, A19-16 = 0010, A15-13 = 001, A4-0 = CIR offset).       ----
---- The control unit stalls in SLEEP while CPSEQ runs (GO .. DONE). ----
---- CPSEQ fetches every word after the operation word itself and   ----
---- ends the instruction with a PC load and a pipe flush.          ----
------------------------------------------------------------------------
library work;
use work.WF68K30L_PKG.all;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity WF68K30L_CPSEQ is
    port (
        CLK         : in std_logic;
        RESET       : in bit;
        GO          : in bit;                              -- control unit enters SLEEP with a CPOP
        OPWORD      : in std_logic_vector(11 downto 0);    -- F-line operation word, bits 11-0
        PC_IN       : in std_logic_vector(31 downto 0);    -- address of the operation word
        INSTR_ADR   : out std_logic_vector(31 downto 0);   -- [CP4] address of the current cp instruction (for format-2 frames)
        SBIT        : in std_logic;
        ACTIVE      : out bit;                             -- CPSEQ owns the operand bus requests
        DONE        : out bit;                             -- strobe: instruction finished
        PC_LOAD     : out bit;                             -- with DONE: load NEW_PC and flush the pipe
        NEW_PC      : out std_logic_vector(31 downto 0);
        TRAP        : out bit;                             -- strobe (before DONE): take exception TRAP_VEC
        TRAP_VEC    : out std_logic_vector(7 downto 0);
        TRAP_FMT2   : out bit;                             -- format 2 frame (cpTRAPcc), else format 0
        BUS_RD      : out bit;
        BUS_WR      : out bit;
        BUS_CIR     : out bit;                             -- the bus cycle is a CIR access (FC = 7)
        BUS_ADR     : out std_logic_vector(31 downto 0);
        BUS_FC      : out std_logic_vector(2 downto 0);
        BUS_SIZE    : out OP_SIZETYPE;
        BUS_WDATA   : out std_logic_vector(31 downto 0);   -- right justified
        DATA_RDY    : in bit;
        DATA_VALID  : in std_logic;
        DATA_IN     : in std_logic_vector(31 downto 0);    -- right justified
        DR_SEL      : out std_logic_vector(2 downto 0);
        DR_VAL      : in std_logic_vector(31 downto 0);
        AR_SEL      : out std_logic_vector(2 downto 0);
        AR_VAL      : in std_logic_vector(31 downto 0);    -- A7 = active stack pointer
        DR_WR       : out bit;
        DR_WSIZE    : out OP_SIZETYPE;
        DR_WSEL     : out std_logic_vector(2 downto 0);
        DR_WDATA    : out std_logic_vector(31 downto 0);
        AR_WR       : out bit;
        AR_WSEL     : out std_logic_vector(2 downto 0);
        AR_WDATA    : out std_logic_vector(31 downto 0)
    );
end entity WF68K30L_CPSEQ;

architecture BEHAVIOUR of WF68K30L_CPSEQ is
    -- [CP5] v4 "slim": one shared 32-bit accumulator adder (EA_ADR + aop) for every effective-address,
    -- branch-target and stack-pointer sum, one FPTR incrementer and one XADR stepper.
    type ST_T is (S_IDLE, S_BUS, S_START, S_GEN_CMD, S_POLL, S_POLL2, S_RESP, S_DISP, S_AFTER,
                  S_EA0, S_EA_AN, S_EA_PI, S_EA_PD, S_EA_D16,
                  S_EA_ABSW, S_EA_ABSH, S_EA_ABSL, S_EA_PCD,
                  S_EA_IX, S_EA_IX2, S_EA_BD1, S_EA_BD2, S_EA_BD4,
                  S_EA_OD0, S_EA_OD1, S_EA_OD2, S_EA_OD4,
                  S_EA_IND, S_EA_INDR, S_EA_ODA,
                  S_X0, S_X_REG, S_X_RREG, S_X_MEM, S_X_MEM2, S_X_END,
                  S_SR0,
                  S_TM0, S_TM1, S_TM2, S_TM3, S_TM4, S_TM5, S_TM6, S_TM_END,
                  S_SV0, S_SV1, S_SV2, S_SV3, S_SV_HDR, S_SV_END,
                  S_RS0, S_RS1, S_RS2, S_RS3, S_RS4, S_RS5, S_RS_END,
                  S_BR0, S_BR1, S_BR2, S_DB0, S_DB1, S_DB2, S_SC0, S_SC1, S_TR0,
                  S_FIN, S_TRAP, S_TRAP2, S_ABORT, S_MBERR);
    signal ST, RET, EA_RET  : ST_T := S_IDLE;
    signal B_RD, B_WR       : bit := '0';
    signal B_ADR            : std_logic_vector(31 downto 0) := (others => '0');
    signal B_FC             : std_logic_vector(2 downto 0) := "111";
    signal B_SZ             : OP_SIZETYPE := WORD;
    signal B_WD             : std_logic_vector(31 downto 0) := (others => '0');
    signal RDAT             : std_logic_vector(31 downto 0) := (others => '0');
    signal BERR             : bit := '0';
    signal OP               : std_logic_vector(11 downto 0) := (others => '0');
    signal IPC, FPTR        : unsigned(31 downto 0) := (others => '0');
    signal CMDW, RESP       : std_logic_vector(15 downto 0) := (others => '0');
    signal PCF              : bit := '0';
    signal FIRST            : bit := '0';
    signal TF               : std_logic := '0';
    signal EA_KIND          : integer range 0 to 2 := 0;     -- 0 Dn, 1 An, 2 memory
    signal EA_PROG          : bit := '0';
    signal EA_ADR           : unsigned(31 downto 0) := (others => '0');
    signal EA_DONE          : bit := '0';
    signal EA_NOSTEP        : bit := '0';
    signal ELEN             : unsigned(7 downto 0) := (others => '0');
    signal XW               : std_logic_vector(15 downto 0) := (others => '0');
    signal IDXV, ODV        : unsigned(31 downto 0) := (others => '0');
    signal BDH              : std_logic_vector(15 downto 0) := (others => '0');
    signal XDIR             : std_logic := '0';
    signal XLEN             : unsigned(7 downto 0) := (others => '0');
    signal XADR             : unsigned(31 downto 0) := (others => '0');
    signal CNT              : unsigned(3 downto 0) := (others => '0');
    signal FMT              : std_logic_vector(15 downto 0) := (others => '0');
    signal T_VEC            : std_logic_vector(7 downto 0) := (others => '0');
    signal T_F2, T_MOVE     : bit := '0';
    signal NPC              : unsigned(31 downto 0) := (others => '0');
    signal RSEL_D, RSEL_A   : std_logic_vector(2 downto 0) := "000";
    signal DRW, ARW         : bit := '0';
    signal DRWSZ            : OP_SIZETYPE := LONG;
    signal DRWSEL, ARWSEL   : std_logic_vector(2 downto 0) := "000";
    signal DRWD, ARWD       : std_logic_vector(31 downto 0) := (others => '0');
    signal DONE_I, PCL_I, TRAP_I : bit := '0';

    function sext16(v : std_logic_vector(15 downto 0)) return unsigned is
    begin return unsigned(resize(signed(v), 32)); end function;
    function sext8(v : std_logic_vector(7 downto 0)) return unsigned is
    begin return unsigned(resize(signed(v), 32)); end function;
    function szof(n : unsigned(7 downto 0)) return OP_SIZETYPE is
    begin
        if n = 1 then return BYTE; elsif n = 2 then return WORD; else return LONG; end if;
    end function;
    function ea_ok(vf : std_logic_vector(2 downto 0); m : std_logic_vector(2 downto 0); r : std_logic_vector(2 downto 0)) return boolean is
        variable dn, an, pcr, imm, bad, memalt, ctl : boolean;
    begin
        dn := m = "000"; an := m = "001";
        pcr := m = "111" and (r = "010" or r = "011");
        imm := m = "111" and r = "100";
        bad := m = "111" and unsigned(r) > 4;
        memalt := not (dn or an or pcr or imm or bad);
        ctl := m = "010" or m = "101" or m = "110" or (m = "111" and unsigned(r) <= 3);
        case vf is
            when "000" => return ctl and not pcr;
            when "001" => return dn or memalt;
            when "010" => return memalt;
            when "011" => return dn or an or memalt;
            when "100" => return ctl;
            when "101" => return not an and not bad;
            when "110" => return not dn and not an and not bad;
            when others => return not bad;
        end case;
    end function;
    function popc(v : std_logic_vector(7 downto 0)) return unsigned is
        variable n : unsigned(3 downto 0) := (others => '0');
    begin
        for i in 0 to 7 loop if v(i) = '1' then n := n + 1; end if; end loop;
        return n;
    end function;
    function ssm(v : integer) return unsigned is   -- small signed constant, 32 bits
    begin return unsigned(to_signed(v, 32)); end function;
begin
    ACTIVE <= '0' when ST = S_IDLE else '1';
    BUS_RD <= '1' when ST = S_BUS and B_RD = '1' and DATA_RDY = '0' else '0';
    BUS_WR <= '1' when ST = S_BUS and B_WR = '1' and DATA_RDY = '0' else '0';
    BUS_CIR <= '1' when ST = S_BUS and B_FC = "111" else '0';
    BUS_ADR <= B_ADR; BUS_FC <= B_FC; BUS_SIZE <= B_SZ; BUS_WDATA <= B_WD;
    DR_SEL <= RSEL_D; AR_SEL <= RSEL_A;
    DR_WR <= DRW; DR_WSIZE <= DRWSZ; DR_WSEL <= DRWSEL; DR_WDATA <= DRWD;
    AR_WR <= ARW; AR_WSEL <= ARWSEL; AR_WDATA <= ARWD;
    DONE <= DONE_I; PC_LOAD <= PCL_I; NEW_PC <= std_logic_vector(NPC);
    TRAP <= TRAP_I; TRAP_VEC <= T_VEC; TRAP_FMT2 <= T_F2;
    INSTR_ADR <= std_logic_vector(IPC); -- [CP4]

    P_SEQ: process
        variable fcd, fcp : std_logic_vector(2 downto 0);
        variable stepv    : unsigned(5 downto 0);
        variable idx      : unsigned(31 downto 0);
        variable chunk    : unsigned(7 downto 0);
        variable r        : std_logic_vector(15 downto 0);
        variable aop, xop, sum : unsigned(31 downto 0);
        variable acc_ea, acc_ar, acc_np, acc_xa, acc_ba, xinc : boolean;
        variable lsel     : integer range 0 to 4;   -- adder left operand: 0 EA_ADR, 1 AR_VAL, 2 FPTR, 3 RDAT
        variable finc     : unsigned(3 downto 0);

        procedure do_rd(a : unsigned(31 downto 0); fc : std_logic_vector(2 downto 0); sz : OP_SIZETYPE; nxt : ST_T) is
        begin
            B_RD <= '1'; B_WR <= '0'; B_ADR <= std_logic_vector(a); B_FC <= fc; B_SZ <= sz; RET <= nxt; ST <= S_BUS;
        end procedure;
        procedure do_wr(a : unsigned(31 downto 0); fc : std_logic_vector(2 downto 0); sz : OP_SIZETYPE;
                         d : std_logic_vector(31 downto 0); nxt : ST_T) is
        begin
            B_RD <= '0'; B_WR <= '1'; B_ADR <= std_logic_vector(a); B_FC <= fc; B_SZ <= sz; B_WD <= d; RET <= nxt; ST <= S_BUS;
        end procedure;
        procedure cir_rd(off : std_logic_vector(4 downto 0); sz : OP_SIZETYPE; nxt : ST_T) is
        begin
            do_rd(x"0002" & "001" & x"00" & unsigned(off), "111", sz, nxt);
        end procedure;
        procedure cir_wr(off : std_logic_vector(4 downto 0); sz : OP_SIZETYPE; d : std_logic_vector(31 downto 0); nxt : ST_T) is
        begin
            do_wr(x"0002" & "001" & x"00" & unsigned(off), "111", sz, d, nxt);
        end procedure;
        procedure take(v : std_logic_vector(7 downto 0); f2 : bit; mv : bit) is
        begin
            T_VEC <= v; T_F2 <= f2; T_MOVE <= mv; ST <= S_TRAP;
        end procedure;
        procedure ea_start(len : unsigned(7 downto 0); nostep : bit; ret_st : ST_T) is
        begin
            ELEN <= len; EA_NOSTEP <= nostep; EA_RET <= ret_st; RSEL_A <= OP(2 downto 0); ST <= S_EA0;
        end procedure;
        procedure ea_fin is
        begin
            EA_KIND <= 2; EA_DONE <= '1'; ST <= EA_RET;
        end procedure;
    begin
        wait until CLK = '1' and CLK' event;
        DONE_I <= '0'; PCL_I <= '0'; TRAP_I <= '0'; DRW <= '0'; ARW <= '0';
        if SBIT = '1' then fcd := "101"; fcp := "110"; else fcd := "001"; fcp := "010"; end if;
        aop := (others => '0'); xop := (others => '0'); finc := (others => '0');
        acc_ea := false; acc_ar := false; acc_np := false; acc_xa := false; acc_ba := false; xinc := false; lsel := 0;
        if ELEN = 1 and OP(2 downto 0) = "111" then stepv := to_unsigned(2, 6); else stepv := ELEN(5 downto 0); end if;
        if RESET = '1' then
            ST <= S_IDLE; B_RD <= '0'; B_WR <= '0';
        else
            case ST is
            when S_IDLE =>
                if GO = '1' and DONE_I = '0' then   -- [CP3] GO is still high in the clock DONE is shown: no restart
                    OP <= OPWORD; IPC <= unsigned(PC_IN); FPTR <= unsigned(PC_IN);
                    EA_DONE <= '0'; PCF <= '0'; FIRST <= '1'; T_F2 <= '0'; T_MOVE <= '0';
                    ST <= S_START;
                end if;

            when S_BUS =>
                if DATA_RDY = '1' then
                    B_RD <= '0'; B_WR <= '0';
                    case B_SZ is
                        when BYTE => RDAT <= x"000000" & DATA_IN(7 downto 0);
                        when WORD => RDAT <= x"0000" & DATA_IN(15 downto 0);
                        when others => RDAT <= DATA_IN;
                    end case;
                    if DATA_VALID = '0' then BERR <= '1'; else BERR <= '0'; end if;
                    if DATA_VALID = '0' and B_FC /= "111" then
                        ST <= S_MBERR;
                    else
                        ST <= RET;
                    end if;
                end if;

            when S_START =>                                               -- FPTR = opword address: step it past the opword
                finc := x"2";
                case OP(8 downto 6) is
                    when "000" | "001" =>
                        do_rd(FPTR, fcp, WORD, S_GEN_CMD); lsel := 2; aop := ssm(2); acc_ba := true;
                    when "010" | "011" =>
                        cir_wr("01110", WORD, x"000000" & "00" & OP(5 downto 0), S_POLL);
                    when "100" =>
                        cir_rd("00100", WORD, S_SV0);
                    when "101" =>
                        if (OP(5 downto 3) = "010" or OP(5 downto 3) = "011" or OP(5 downto 3) = "101" or OP(5 downto 3) = "110" or
                            (OP(5 downto 3) = "111" and unsigned(OP(2 downto 0)) <= 3)) then
                            ea_start(x"00", '1', S_RS0);
                        else
                            take(x"0B", '0', '0');
                        end if;
                    when others =>
                        take(x"0B", '0', '0');
                end case;

            when S_GEN_CMD =>
                CMDW <= RDAT(15 downto 0);
                if OP(8 downto 6) = "000" then
                    finc := x"2";
                    cir_wr("01010", WORD, RDAT, S_POLL);
                else
                    if OP(5 downto 3) = "111" and OP(2 downto 0) = "010" then finc := x"4";
                    elsif OP(5 downto 3) = "111" and OP(2 downto 0) = "011" then finc := x"6";
                    else finc := x"2"; end if;
                    cir_wr("01110", WORD, x"000000" & "00" & RDAT(5 downto 0), S_POLL);
                end if;

            when S_POLL =>
                if BERR = '1' and FIRST = '1' then
                    take(x"0B", '0', '0');
                else
                    FIRST <= '0';
                    cir_rd("00000", WORD, S_RESP);
                end if;
            when S_POLL2 =>
                cir_rd("00000", WORD, S_RESP);
            when S_RESP =>
                RESP <= RDAT(15 downto 0); PCF <= '0';
                if BERR = '1' then ST <= S_ABORT; T_VEC <= x"0D"; else ST <= S_DISP; end if;

            when S_DISP =>
                r := RESP;
                if r(14) = '1' and PCF = '0' then
                    PCF <= '1';
                    cir_wr("11000", LONG, std_logic_vector(IPC), S_DISP);
                elsif r(13 downto 9) = "00100" then
                    if r(15) = '1' then
                        ST <= S_POLL2;
                    else
                        TF <= r(0); ST <= S_AFTER;
                    end if;
                elsif r(12 downto 11) = "10" then
                    XDIR <= r(13); XLEN <= unsigned(r(7 downto 0));
                    if r(7 downto 0) = x"00" or unsigned(r(7 downto 0)) > 12 then
                        ST <= S_ABORT; T_VEC <= x"0D";
                    elsif not ea_ok(r(10 downto 8), OP(5 downto 3), OP(2 downto 0)) then
                        ST <= S_ABORT; T_VEC <= x"0B";
                    elsif (OP(5 downto 3) = "000" or OP(5 downto 3) = "001") and unsigned(r(7 downto 0)) > 4 then
                        ST <= S_ABORT; T_VEC <= x"0B";
                    elsif EA_DONE = '1' then
                        ST <= S_X0;
                    else
                        ea_start(unsigned(r(7 downto 0)), '0', S_X0);
                    end if;
                elsif r(12 downto 8) = "01100" and r(13) = '0' then
                    RSEL_D <= r(2 downto 0); RSEL_A <= r(2 downto 0); ST <= S_SR0;
                elsif r(12 downto 8) = "00001" then
                    XDIR <= r(13);
                    cir_rd("10100", WORD, S_TM0);
                elsif r(13 downto 8) = "011100" then
                    T_VEC <= r(7 downto 0); T_MOVE <= '0';
                    cir_wr("00010", WORD, x"00000002", S_TRAP);
                elsif r(13 downto 8) = "011101" or r(13 downto 8) = "011110" then
                    T_VEC <= r(7 downto 0); T_MOVE <= '1'; NPC <= FPTR;
                    cir_wr("00010", WORD, x"00000002", S_TRAP);
                else
                    ST <= S_ABORT; T_VEC <= x"0D";
                end if;

            when S_MBERR =>
                T_MOVE <= '0'; NPC <= IPC;
                cir_wr("00010", WORD, x"00000001", S_FIN);
            when S_ABORT =>
                T_MOVE <= '0';
                cir_wr("00010", WORD, x"00000001", S_TRAP);

            -------------------------------------------------- effective address
            when S_EA0 =>
                EA_PROG <= '0';
                case OP(5 downto 3) is
                    when "000" => EA_KIND <= 0; EA_DONE <= '1'; ST <= EA_RET;
                    when "001" => EA_KIND <= 1; EA_DONE <= '1'; ST <= EA_RET;
                    when "010" | "110" => ST <= S_EA_AN;
                    when "011" => ST <= S_EA_PI;
                    when "100" => ST <= S_EA_PD;
                    when "101" => do_rd(FPTR, fcp, WORD, S_EA_D16);
                    when others =>
                        case OP(2 downto 0) is
                            when "000" => do_rd(FPTR, fcp, WORD, S_EA_ABSW);
                            when "001" => do_rd(FPTR, fcp, WORD, S_EA_ABSH);
                            when "010" => EA_ADR <= FPTR; do_rd(FPTR, fcp, WORD, S_EA_PCD);
                            when "011" => EA_ADR <= FPTR; do_rd(FPTR, fcp, WORD, S_EA_IX);
                            when "100" =>
                                EA_PROG <= '1'; lsel := 2; acc_ea := true;
                                if ELEN = 1 then finc := x"2"; aop := ssm(1);     -- byte immediate: low byte of the word
                                else finc := ELEN(3 downto 0); end if;
                                ea_fin;
                            when others => ST <= S_ABORT; T_VEC <= x"0B";
                        end case;
                end case;
            when S_EA_AN =>                                               -- AR_VAL valid (RSEL_A set one clock ago)
                EA_ADR <= unsigned(AR_VAL);
                if OP(5 downto 3) = "110" then do_rd(FPTR, fcp, WORD, S_EA_IX);
                else ea_fin; end if;
            when S_EA_PI =>
                EA_ADR <= unsigned(AR_VAL); ea_fin;
                if EA_NOSTEP = '0' then
                    lsel := 1; aop := resize(stepv, 32); acc_ar := true; ARW <= '1'; ARWSEL <= OP(2 downto 0);
                end if;
            when S_EA_PD =>
                ea_fin; lsel := 1; acc_ea := true;
                if EA_NOSTEP = '0' then
                    aop := unsigned(resize(-signed('0' & stepv), 32)); acc_ar := true; ARW <= '1'; ARWSEL <= OP(2 downto 0);
                end if;
            when S_EA_D16 =>
                finc := x"2"; lsel := 1; aop := sext16(RDAT(15 downto 0)); acc_ea := true; ea_fin;
            when S_EA_ABSW =>
                finc := x"2"; EA_ADR <= sext16(RDAT(15 downto 0)); ea_fin;
            when S_EA_ABSH =>
                finc := x"2"; BDH <= RDAT(15 downto 0);
                do_rd(FPTR, fcp, WORD, S_EA_ABSL); lsel := 2; aop := ssm(2); acc_ba := true;
            when S_EA_ABSL =>
                finc := x"2"; EA_ADR <= unsigned(BDH & RDAT(15 downto 0)); ea_fin;
            when S_EA_PCD =>
                finc := x"2"; aop := sext16(RDAT(15 downto 0)); acc_ea := true; ea_fin;
            when S_EA_IX =>                                               -- EA_ADR holds the base (An or PC)
                XW <= RDAT(15 downto 0); finc := x"2";
                RSEL_D <= RDAT(14 downto 12); RSEL_A <= RDAT(14 downto 12);
                if RDAT(8) = '0' then aop := sext8(RDAT(7 downto 0)); acc_ea := true; end if;   -- brief: base + d8 now
                ST <= S_EA_IX2;
            when S_EA_IX2 =>
                if XW(15) = '1' then idx := unsigned(AR_VAL); else idx := unsigned(DR_VAL); end if;
                if XW(11) = '0' then idx := sext16(std_logic_vector(idx(15 downto 0))); end if;
                case XW(10 downto 9) is
                    when "01" => idx := idx(30 downto 0) & '0';
                    when "10" => idx := idx(29 downto 0) & "00";
                    when "11" => idx := idx(28 downto 0) & "000";
                    when others => null;
                end case;
                ODV <= (others => '0');
                if XW(8) = '0' then                                       -- brief format: (base + d8) + Xn
                    aop := idx; acc_ea := true; ea_fin;
                else                                                      -- full format
                    if XW(7) = '1' then EA_ADR <= (others => '0'); end if;
                    if XW(6) = '1' then IDXV <= (others => '0'); else IDXV <= idx; end if;
                    case XW(5 downto 4) is
                        when "10" => do_rd(FPTR, fcp, WORD, S_EA_BD1);
                        when "11" => do_rd(FPTR, fcp, WORD, S_EA_BD2);
                        when "01" => ST <= S_EA_OD0;
                        when others => ST <= S_ABORT; T_VEC <= x"0B";
                    end case;
                end if;
            when S_EA_BD1 =>
                finc := x"2"; aop := sext16(RDAT(15 downto 0)); acc_ea := true; ST <= S_EA_OD0;
            when S_EA_BD2 =>
                finc := x"2"; BDH <= RDAT(15 downto 0);
                do_rd(FPTR, fcp, WORD, S_EA_BD4); lsel := 2; aop := ssm(2); acc_ba := true;
            when S_EA_BD4 =>
                finc := x"2"; aop := unsigned(BDH & RDAT(15 downto 0)); acc_ea := true; ST <= S_EA_OD0;
            when S_EA_OD0 =>                                              -- EA_ADR = base + bd
                case XW(1 downto 0) is
                    when "00" => aop := IDXV; acc_ea := true; ea_fin;     -- no memory indirection
                    when "01" => ST <= S_EA_IND;
                    when "10" => do_rd(FPTR, fcp, WORD, S_EA_OD1);
                    when others => do_rd(FPTR, fcp, WORD, S_EA_OD2);
                end case;
            when S_EA_OD1 =>
                finc := x"2"; ODV <= sext16(RDAT(15 downto 0)); ST <= S_EA_IND;
            when S_EA_OD2 =>
                finc := x"2"; ODV(31 downto 16) <= unsigned(RDAT(15 downto 0));
                do_rd(FPTR, fcp, WORD, S_EA_OD4); lsel := 2; aop := ssm(2); acc_ba := true;
            when S_EA_OD4 =>
                finc := x"2"; ODV(15 downto 0) <= unsigned(RDAT(15 downto 0)); ST <= S_EA_IND;
            when S_EA_IND =>                                              -- read the memory pointer
                do_rd(EA_ADR, fcd, LONG, S_EA_INDR);
                if XW(2) = '0' then aop := IDXV; acc_ba := true; end if;  -- preindexed (IDXV = 0 when suppressed)
            when S_EA_INDR =>
                lsel := 3; acc_ea := true;
                if XW(2) = '1' then aop := IDXV; ST <= S_EA_ODA;          -- postindexed: pointer + Xn, then + od
                else aop := ODV; ea_fin; end if;
            when S_EA_ODA =>
                aop := ODV; acc_ea := true; ea_fin;

            -------------------------------------------------- evaluate <ea> and transfer data
            when S_X0 =>
                XADR <= EA_ADR;
                RSEL_D <= OP(2 downto 0); RSEL_A <= OP(2 downto 0);
                if EA_KIND = 2 then ST <= S_X_MEM; else ST <= S_X_REG; end if;
            when S_X_REG =>
                if XDIR = '0' then
                    if EA_KIND = 0 then
                        case XLEN is
                            when x"01" => cir_wr("10000", BYTE, DR_VAL, S_X_END);
                            when x"02" => cir_wr("10000", WORD, DR_VAL, S_X_END);
                            when others => cir_wr("10000", LONG, DR_VAL, S_X_END);
                        end case;
                    else
                        cir_wr("10000", LONG, AR_VAL, S_X_END);
                    end if;
                else
                    if EA_KIND = 0 then cir_rd("10000", szof(XLEN), S_X_RREG);
                    else cir_rd("10000", LONG, S_X_RREG); end if;
                end if;
            when S_X_RREG =>
                if EA_KIND = 0 then
                    DRW <= '1'; DRWSZ <= szof(XLEN); DRWSEL <= OP(2 downto 0); DRWD <= RDAT;
                else
                    ARW <= '1'; ARWSEL <= OP(2 downto 0); ARWD <= RDAT;
                end if;
                ST <= S_X_END;
            when S_X_MEM =>
                if XLEN = 0 then
                    ST <= S_X_END;
                else
                    if XLEN >= 4 then chunk := to_unsigned(4, 8); else chunk := XLEN; end if;
                    if XDIR = '0' then
                        if EA_PROG = '1' then do_rd(XADR, fcp, szof(chunk), S_X_MEM2);
                        else do_rd(XADR, fcd, szof(chunk), S_X_MEM2); end if;
                    else
                        cir_rd("10000", szof(chunk), S_X_MEM2);
                    end if;
                end if;
            when S_X_MEM2 =>
                if XLEN >= 4 then chunk := to_unsigned(4, 8); else chunk := XLEN; end if;
                lsel := 4; aop := resize(chunk, 32); acc_xa := true; XLEN <= XLEN - chunk;
                if XDIR = '0' then cir_wr("10000", szof(chunk), RDAT, S_X_MEM);
                else do_wr(XADR, fcd, szof(chunk), RDAT, S_X_MEM); end if;
            when S_X_END =>
                if RESP(15) = '1' then ST <= S_POLL2; else TF <= '0'; ST <= S_AFTER; end if;

            when S_SR0 =>
                if RESP(3) = '1' then cir_wr("10000", LONG, AR_VAL, S_X_END);
                else cir_wr("10000", LONG, DR_VAL, S_X_END); end if;

            -------------------------------------------------- transfer multiple coprocessor registers (12 bytes each)
            when S_TM0 =>
                CNT <= popc(RDAT(15 downto 8));
                if XDIR = '0' and not (OP(5 downto 3) = "011" or (ea_ok("100", OP(5 downto 3), OP(2 downto 0)))) then
                    ST <= S_ABORT; T_VEC <= x"0B";
                elsif XDIR = '1' and not (OP(5 downto 3) = "100" or (ea_ok("000", OP(5 downto 3), OP(2 downto 0)))) then
                    ST <= S_ABORT; T_VEC <= x"0B";
                else
                    ea_start(x"0C", '1', S_TM1);
                end if;
            when S_TM1 =>
                XADR <= EA_ADR; ST <= S_TM2;
            when S_TM2 =>
                if CNT = 0 then
                    ST <= S_TM_END;
                else
                    CNT <= CNT - 1; XLEN <= x"0C"; EA_PROG <= '0';
                    if OP(5 downto 3) = "100" then lsel := 4; aop := ssm(-12); acc_xa := true; end if;
                    ST <= S_TM3;
                end if;
            when S_TM3 =>
                if XLEN = 0 then
                    if OP(5 downto 3) = "100" then ST <= S_TM6; else ST <= S_TM2; end if;
                elsif XDIR = '0' then
                    do_rd(XADR, fcd, LONG, S_TM4);
                else
                    cir_rd("10000", LONG, S_TM5);
                end if;
            when S_TM4 =>
                XLEN <= XLEN - 4; lsel := 4; aop := ssm(4); acc_xa := true;
                cir_wr("10000", LONG, RDAT, S_TM3);
            when S_TM5 =>
                XLEN <= XLEN - 4; lsel := 4; aop := ssm(4); acc_xa := true;
                do_wr(XADR, fcd, LONG, RDAT, S_TM3);
            when S_TM6 =>                                                 -- -(An): back to the start of this block
                lsel := 4; aop := ssm(-12); acc_xa := true; ST <= S_TM2;
            when S_TM_END =>
                if OP(5 downto 3) = "011" or OP(5 downto 3) = "100" then
                    ARW <= '1'; ARWSEL <= OP(2 downto 0); ARWD <= std_logic_vector(XADR);
                end if;
                ST <= S_X_END;

            -------------------------------------------------- cpSAVE
            when S_SV0 =>
                if BERR = '1' then
                    take(x"0B", '0', '0');
                elsif RDAT(15 downto 8) = x"01" then
                    cir_rd("00100", WORD, S_SV0);
                elsif not (OP(5 downto 3) = "100" or ea_ok("000", OP(5 downto 3), OP(2 downto 0))) then
                    take(x"0B", '0', '0');
                else
                    FMT <= RDAT(15 downto 0); FIRST <= '0';
                    ea_start(x"00", '1', S_SV1);
                end if;
            when S_SV1 =>                                                 -- XADR: first data long; it ends on the frame base
                acc_xa := true;
                if OP(5 downto 3) = "100" then aop := ssm(-4);
                else aop := resize(unsigned(FMT(7 downto 0)), 32); end if;
                XLEN <= unsigned(FMT(7 downto 0)); ST <= S_SV2;
            when S_SV2 =>
                if XLEN = 0 then
                    ST <= S_SV_HDR;
                else
                    cir_rd("10000", LONG, S_SV3);
                end if;
            when S_SV3 =>
                XLEN <= XLEN - 4; lsel := 4; aop := ssm(-4); acc_xa := true;
                do_wr(XADR, fcd, LONG, RDAT, S_SV2);
            when S_SV_HDR =>
                do_wr(XADR, fcd, LONG, FMT & x"0000", S_SV_END);
            when S_SV_END =>
                if OP(5 downto 3) = "100" then
                    ARW <= '1'; ARWSEL <= OP(2 downto 0); ARWD <= std_logic_vector(XADR);
                end if;
                NPC <= FPTR; ST <= S_FIN;

            -------------------------------------------------- cpRESTORE (EA_ADR stays the frame base)
            when S_RS0 =>
                do_rd(EA_ADR, fcd, LONG, S_RS1);
            when S_RS1 =>
                FMT <= RDAT(31 downto 16);
                cir_wr("00110", WORD, x"0000" & RDAT(31 downto 16), S_RS2);
            when S_RS2 =>
                if BERR = '1' then take(x"0B", '0', '0');
                else FIRST <= '0'; cir_rd("00110", WORD, S_RS3); end if;
            when S_RS3 =>
                if RDAT(15 downto 8) = x"02" then
                    take(x"0E", '0', '0');
                elsif RDAT(15 downto 8) = x"00" then
                    XLEN <= x"00"; acc_xa := true; ST <= S_RS4;
                else
                    XLEN <= unsigned(RDAT(7 downto 0)); FMT <= RDAT(15 downto 0);
                    aop := resize(unsigned(RDAT(7 downto 0)), 32); acc_xa := true; ST <= S_RS4;
                end if;
            when S_RS4 =>
                if XLEN = 0 then
                    ST <= S_RS_END;
                else
                    do_rd(XADR, fcd, LONG, S_RS5);
                end if;
            when S_RS5 =>
                XLEN <= XLEN - 4; lsel := 4; aop := ssm(-4); acc_xa := true;
                cir_wr("10000", LONG, RDAT, S_RS4);
            when S_RS_END =>
                if OP(5 downto 3) = "011" then
                    ARW <= '1'; ARWSEL <= OP(2 downto 0); acc_ar := true;
                    if FMT(15 downto 8) = x"00" then aop := ssm(4);
                    else aop := resize(unsigned(FMT(7 downto 0)), 32) + 4; end if;
                end if;
                NPC <= FPTR; ST <= S_FIN;

            -------------------------------------------------- completion after the final null primitive
            when S_AFTER =>
                case OP(8 downto 6) is
                    when "000" =>
                        NPC <= FPTR; ST <= S_FIN;
                    when "001" =>
                        if OP(5 downto 3) = "001" then ST <= S_DB0;
                        elsif OP(5 downto 3) = "111" and (OP(2 downto 0) = "010" or OP(2 downto 0) = "011" or OP(2 downto 0) = "100") then
                            ST <= S_TR0;
                        else
                            if not ea_ok("001", OP(5 downto 3), OP(2 downto 0)) then
                                take(x"0B", '0', '0');
                            else
                                ea_start(x"01", '0', S_SC0);
                            end if;
                        end if;
                    when others => ST <= S_BR0;
                end case;
            when S_BR0 =>                                                 -- FPTR = opword + 2
                if TF = '1' then
                    EA_ADR <= FPTR; do_rd(FPTR, fcp, WORD, S_BR1);
                else
                    lsel := 2; acc_np := true; ST <= S_FIN;
                    if OP(6) = '1' then aop := ssm(4); else aop := ssm(2); end if;
                end if;
            when S_BR1 =>
                if OP(6) = '1' then
                    BDH <= RDAT(15 downto 0);
                    do_rd(FPTR, fcp, WORD, S_BR2); lsel := 2; aop := ssm(2); acc_ba := true;
                else
                    aop := sext16(RDAT(15 downto 0)); acc_np := true; ST <= S_FIN;
                end if;
            when S_BR2 =>
                aop := unsigned(BDH & RDAT(15 downto 0)); acc_np := true; ST <= S_FIN;
            when S_DB0 =>                                                 -- FPTR = opword + 4
                if TF = '1' then lsel := 2; aop := ssm(2); acc_np := true; ST <= S_FIN;
                else RSEL_D <= OP(2 downto 0); ST <= S_DB1; end if;
            when S_DB1 =>
                DRW <= '1'; DRWSZ <= WORD; DRWSEL <= OP(2 downto 0);
                DRWD <= x"0000" & std_logic_vector(unsigned(DR_VAL(15 downto 0)) - 1);
                if DR_VAL(15 downto 0) = x"0000" then lsel := 2; aop := ssm(2); acc_np := true; ST <= S_FIN;
                else do_rd(FPTR, fcp, WORD, S_DB2); end if;
            when S_DB2 =>
                lsel := 2; aop := sext16(RDAT(15 downto 0)); acc_np := true; ST <= S_FIN;
            when S_SC0 =>
                RSEL_D <= OP(2 downto 0);
                if EA_KIND = 0 then
                    DRW <= '1'; DRWSZ <= BYTE; DRWSEL <= OP(2 downto 0);
                    DRWD <= (others => TF); NPC <= FPTR; ST <= S_FIN;
                else
                    do_wr(EA_ADR, fcd, BYTE, x"000000" & TF & TF & TF & TF & TF & TF & TF & TF, S_SC1);
                end if;
            when S_SC1 =>
                NPC <= FPTR; ST <= S_FIN;
            when S_TR0 =>
                NPC <= FPTR;
                if TF = '1' then T_VEC <= x"07"; T_F2 <= '1'; T_MOVE <= '1'; ST <= S_TRAP;
                else ST <= S_FIN; end if;

            when S_FIN =>
                DONE_I <= '1'; PCL_I <= '1'; ST <= S_IDLE;
            when S_TRAP =>
                TRAP_I <= '1'; ST <= S_TRAP2;
                if T_MOVE = '0' then NPC <= IPC; end if;
            when S_TRAP2 =>
                DONE_I <= '1'; PCL_I <= '1'; ST <= S_IDLE;
            when others => ST <= S_IDLE;
            end case;

            -- shared arithmetic
            case lsel is
                when 1 => sum := unsigned(AR_VAL) + aop;
                when 2 => sum := FPTR + aop;
                when 3 => sum := unsigned(RDAT) + aop;
                when 4 => sum := XADR + aop; -- [CPx] FMOVEM/FSAVE/FRESTORE address step on the shared adder
                when others => sum := EA_ADR + aop;
            end case;
            if acc_ba then B_ADR <= std_logic_vector(sum); end if;
            if acc_ea then EA_ADR <= sum; end if;
            if acc_ar then ARWD <= std_logic_vector(sum); end if;
            if acc_np then NPC <= sum; end if;
            if acc_xa then XADR <= sum; end if;
            if finc /= 0 then FPTR <= FPTR + resize(finc, 32); end if;
        end if;
    end process P_SEQ;
end architecture BEHAVIOUR;
