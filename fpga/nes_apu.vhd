-- Chip sonoro del NES (2A03): due onde quadre, triangolo, rumore e campioni.
-- Tutto avanza con "tick", un impulso per ogni ciclo della CPU.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity nes_apu is
  port (
    clk    : in  std_logic;
    rst    : in  std_logic;
    tick   : in  std_logic;
    -- registri $4000-$4017
    wr     : in  std_logic;
    rd     : in  std_logic;                       -- lettura di $4015
    reg    : in  std_logic_vector(4 downto 0);
    wd     : in  std_logic_vector(7 downto 0);
    status : out std_logic_vector(7 downto 0);
    irq    : out std_logic;
    -- lettura dei campioni dalla cartuccia
    dmc_req : out std_logic;
    dmc_a   : out std_logic_vector(14 downto 0);  -- da $8000
    dmc_ack : in  std_logic;
    dmc_d   : in  std_logic_vector(7 downto 0);
    -- uscita con segno; sample_t cambia a ogni nuovo valore
    sample   : out std_logic_vector(15 downto 0);
    sample_t : out std_logic);
end entity;

architecture rtl of nes_apu is
  type int_t is array (natural range <>) of integer range 0 to 65535;

  constant LEN : int_t(0 to 31) := (
    10, 254, 20, 2, 40, 4, 80, 6, 160, 8, 60, 10, 14, 12, 26, 14,
    12, 16, 24, 18, 48, 20, 96, 22, 192, 24, 72, 26, 16, 28, 32, 30);
  constant NOISE_T : int_t(0 to 15) := (
    4, 8, 16, 32, 64, 96, 128, 160, 202, 254, 380, 508, 762, 1016, 2034, 4068);
  constant DMC_T : int_t(0 to 15) := (
    428, 380, 340, 320, 286, 254, 226, 214, 190, 160, 142, 128, 106, 84, 72, 54);

  -- Il miscelatore del 2A03 non e' lineare: 60000 = livello massimo
  constant MIX_P : int_t(0 to 31) := (
    0, 699, 1382, 2048, 2698, 3334, 3955, 4562, 5155, 5735,
    6302, 6857, 7401, 7932, 8453, 8963, 9462, 9951, 10430, 10900,
    11360, 11812, 12254, 12688, 13114, 13532, 13942, 14345, 14740, 15128,
    15509, 15509);
  constant MIX_T : int_t(0 to 255) := (
    0, 402, 801, 1196, 1588, 1978, 2364, 2746, 3126, 3503,
    3877, 4248, 4616, 4981, 5343, 5703, 6060, 6414, 6765, 7114,
    7460, 7803, 8144, 8482, 8818, 9151, 9481, 9810, 10135, 10459,
    10780, 11099, 11415, 11729, 12041, 12351, 12658, 12963, 13266, 13567,
    13866, 14163, 14457, 14750, 15040, 15329, 15615, 15900, 16182, 16463,
    16741, 17018, 17293, 17566, 17837, 18107, 18375, 18640, 18904, 19167,
    19427, 19686, 19943, 20199, 20453, 20705, 20956, 21204, 21452, 21698,
    21942, 22184, 22426, 22665, 22903, 23140, 23375, 23608, 23841, 24071,
    24301, 24529, 24755, 24980, 25204, 25426, 25647, 25867, 26085, 26302,
    26518, 26732, 26946, 27157, 27368, 27577, 27786, 27993, 28198, 28403,
    28606, 28808, 29009, 29209, 29408, 29605, 29802, 29997, 30191, 30384,
    30576, 30767, 30957, 31145, 31333, 31520, 31705, 31890, 32074, 32256,
    32438, 32618, 32798, 32976, 33154, 33330, 33506, 33681, 33855, 34027,
    34199, 34370, 34540, 34710, 34878, 35045, 35212, 35377, 35542, 35706,
    35869, 36031, 36193, 36353, 36513, 36672, 36830, 36987, 37144, 37299,
    37454, 37608, 37761, 37914, 38066, 38217, 38367, 38516, 38665, 38813,
    38960, 39107, 39253, 39398, 39542, 39686, 39829, 39971, 40113, 40254,
    40394, 40533, 40672, 40810, 40948, 41085, 41221, 41357, 41492, 41626,
    41759, 41892, 42025, 42157, 42288, 42418, 42548, 42678, 42806, 42935,
    43062, 43189, 43315, 43441, 43566, 43691, 43815, 43939, 44062, 44184,
    44306, 44427, 44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548,
    44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548,
    44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548,
    44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548,
    44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548, 44548,
    44548, 44548, 44548, 44548, 44548, 44548);

  type u1_t is array (0 to 1) of std_logic;
  type u2_t is array (0 to 1) of std_logic_vector(1 downto 0);
  type u3_t is array (0 to 1) of unsigned(2 downto 0);
  type u11_t is array (0 to 1) of unsigned(10 downto 0);
  -- 0 e 1 onde quadre, 2 rumore (inviluppi); 0-3 durate (3 = triangolo)
  type e1_t is array (0 to 2) of std_logic;
  type e4_t is array (0 to 2) of unsigned(3 downto 0);
  type l1_t is array (0 to 3) of std_logic;
  type l8_t is array (0 to 3) of unsigned(7 downto 0);

  signal en        : l1_t := (others => '0');
  signal halt      : l1_t := (others => '0');
  signal length    : l8_t := (others => (others => '0'));

  signal constv, e_start : e1_t := (others => '0');
  signal vol, e_div, e_lev : e4_t := (others => (others => '0'));

  signal duty      : u2_t := (others => "00");
  signal period, timer : u11_t := (others => (others => '0'));
  signal seq       : u3_t := (others => "000");
  signal sw_en, sw_neg, sw_rel : u1_t := (others => '0');
  signal sw_per, sw_sh, sw_div : u3_t := (others => "000");

  signal t_period, t_timer : unsigned(10 downto 0) := (others => '0');
  signal t_seq     : unsigned(4 downto 0) := (others => '0');
  signal lin, lin_set : unsigned(6 downto 0) := (others => '0');
  signal lin_rel   : std_logic := '0';

  signal n_mode    : std_logic := '0';
  signal n_per     : unsigned(3 downto 0) := (others => '0');
  signal n_timer   : unsigned(11 downto 0) := (others => '0');
  signal lfsr      : std_logic_vector(14 downto 0) := (0 => '1', others => '0');

  signal d_irq_en, d_loop, d_irq : std_logic := '0';
  signal d_rate    : unsigned(3 downto 0) := (others => '0');
  signal d_timer   : unsigned(8 downto 0) := (others => '0');
  signal d_out     : unsigned(6 downto 0) := (others => '0');
  signal d_start, d_len : unsigned(7 downto 0) := (others => '0');
  signal d_addr    : unsigned(14 downto 0) := (others => '0');
  signal d_left    : unsigned(11 downto 0) := (others => '0');
  signal d_buf, d_sh : std_logic_vector(7 downto 0) := (others => '0');
  signal d_full, d_mute : std_logic := '0';
  signal d_bits    : unsigned(2 downto 0) := (others => '0');

  signal fc        : unsigned(15 downto 0) := (others => '0');
  signal fc_mode, fc_noirq, f_irq : std_logic := '0';
  signal fc_wait   : unsigned(2 downto 0) := (others => '0');
  signal half_clk  : std_logic := '0';

  -- miscelazione e filtri
  signal t1, t2, t3, t4, t5 : std_logic := '0';
  signal o_p0, o_p1, o_t, o_n : unsigned(3 downto 0) := (others => '0');
  signal ip        : unsigned(4 downto 0) := (others => '0');
  signal it        : unsigned(7 downto 0) := (others => '0');
  signal mp, mt    : unsigned(15 downto 0) := (others => '0');
  signal lp1, lp2  : signed(25 downto 0) := (others => '0');   -- 8 bit di frazione
  signal dc        : signed(28 downto 0) := (others => '0');   -- 11 bit di frazione
  signal div4      : unsigned(1 downto 0) := (others => '0');
  signal tgl       : std_logic := '0';

  function duty_bit(d : std_logic_vector(1 downto 0); s : unsigned(2 downto 0)) return std_logic is
    variable v : std_logic_vector(0 to 7);
  begin
    case d is
      when "00"   => v := "01000000";
      when "01"   => v := "01100000";
      when "10"   => v := "01111000";
      when others => v := "10011111";
    end case;
    return v(to_integer(s));
  end function;

  function nz(a : unsigned) return std_logic is
  begin
    if a = 0 then return '0'; else return '1'; end if;
  end function;
begin
  status <= d_irq & f_irq & '0' & nz(d_left) & nz(length(2)) & nz(length(3))
            & nz(length(1)) & nz(length(0));
  irq <= d_irq or f_irq;
  dmc_req <= '1' when d_full = '0' and d_left /= 0 else '0';
  dmc_a <= std_logic_vector(d_addr);

  process (clk)
    variable q, h  : std_logic;
    variable ch    : integer range 0 to 3;
    variable delta : unsigned(11 downto 0);
    variable targ  : u11_t;
    variable mute  : u1_t;
    variable level : unsigned(3 downto 0);
    variable fb    : std_logic;
  begin
    if rising_edge(clk) then
      -- nuovo periodo calcolato dallo sweep
      for i in 0 to 1 loop
        delta := '0' & shift_right(period(i), to_integer(sw_sh(i)));
        mute(i) := '0';
        if sw_neg(i) = '1' then
          targ(i) := period(i) - delta(10 downto 0);
          if i = 0 then targ(i) := targ(i) - 1; end if;
        else
          delta := delta + period(i);
          targ(i) := delta(10 downto 0);
          mute(i) := delta(11);
        end if;
        if period(i) < 8 then mute(i) := '1'; end if;
      end loop;

      ----------------------------------------------------------------
      -- campione ricevuto dalla cartuccia
      ----------------------------------------------------------------
      if dmc_ack = '1' then
        d_buf <= dmc_d; d_full <= '1';
        d_addr <= d_addr + 1;
        d_left <= d_left - 1;
        if d_left = 1 then
          if d_loop = '1' then
            d_addr <= '1' & d_start & "000000";
            d_left <= d_len & "0001";
          elsif d_irq_en = '1' then
            d_irq <= '1';
          end if;
        end if;
      end if;

      if tick = '1' then
        --------------------------------------------------------------
        -- sequenza: circa 240 Hz (q) e 120 Hz (h)
        --------------------------------------------------------------
        q := '0'; h := '0';
        fc <= fc + 1;
        if fc = 7456 or fc = 22370 then q := '1'; end if;
        if fc = 14912 then q := '1'; h := '1'; end if;
        if fc_mode = '0' then
          if fc >= 29827 and fc_noirq = '0' then f_irq <= '1'; end if;
          if fc = 29828 then q := '1'; h := '1'; end if;
          if fc = 29829 then fc <= (others => '0'); end if;
        else
          if fc = 37280 then q := '1'; h := '1'; end if;
          if fc = 37281 then fc <= (others => '0'); end if;
        end if;
        if fc_wait /= 0 then
          fc_wait <= fc_wait - 1;
          if fc_wait = 1 then
            fc <= (others => '0');
            if fc_mode = '1' then q := '1'; h := '1'; end if;
          end if;
        end if;

        if q = '1' then
          for i in 0 to 2 loop
            if e_start(i) = '1' then
              e_start(i) <= '0'; e_lev(i) <= x"F"; e_div(i) <= vol(i);
            elsif e_div(i) /= 0 then
              e_div(i) <= e_div(i) - 1;
            else
              e_div(i) <= vol(i);
              if e_lev(i) /= 0 then e_lev(i) <= e_lev(i) - 1;
              elsif halt(i) = '1' then e_lev(i) <= x"F"; end if;
            end if;
          end loop;
          if lin_rel = '1' then lin <= lin_set;
          elsif lin /= 0 then lin <= lin - 1; end if;
          if halt(3) = '0' then lin_rel <= '0'; end if;
        end if;

        if h = '1' then
          for i in 0 to 3 loop
            if halt(i) = '0' and length(i) /= 0 then length(i) <= length(i) - 1; end if;
          end loop;
          for i in 0 to 1 loop
            if sw_div(i) = 0 and sw_en(i) = '1' and sw_sh(i) /= 0 and mute(i) = '0' then
              period(i) <= targ(i);
            end if;
            if sw_div(i) = 0 or sw_rel(i) = '1' then
              sw_div(i) <= sw_per(i); sw_rel(i) <= '0';
            else
              sw_div(i) <= sw_div(i) - 1;
            end if;
          end loop;
        end if;

        --------------------------------------------------------------
        -- oscillatori
        --------------------------------------------------------------
        half_clk <= not half_clk;
        if half_clk = '1' then
          for i in 0 to 1 loop
            if timer(i) = 0 then
              timer(i) <= period(i); seq(i) <= seq(i) + 1;
            else
              timer(i) <= timer(i) - 1;
            end if;
          end loop;
        end if;

        if t_timer = 0 then
          t_timer <= t_period;
          -- sotto 2 il tono non e' udibile: fermo, per non fare rumore
          if length(3) /= 0 and lin /= 0 and t_period > 1 then t_seq <= t_seq + 1; end if;
        else
          t_timer <= t_timer - 1;
        end if;

        if n_timer = 0 then
          n_timer <= to_unsigned(NOISE_T(to_integer(n_per)) - 1, 12);
          if n_mode = '1' then fb := lfsr(0) xor lfsr(6);
          else fb := lfsr(0) xor lfsr(1); end if;
          lfsr <= fb & lfsr(14 downto 1);
        else
          n_timer <= n_timer - 1;
        end if;

        if d_timer = 0 then
          d_timer <= to_unsigned(DMC_T(to_integer(d_rate)) - 1, 9);
          if d_mute = '0' then
            if d_sh(0) = '1' and d_out < 126 then d_out <= d_out + 2; end if;
            if d_sh(0) = '0' and d_out > 1 then d_out <= d_out - 2; end if;
          end if;
          d_sh <= '0' & d_sh(7 downto 1);
          d_bits <= d_bits - 1;
          if d_bits = 0 then
            d_mute <= not d_full;
            if d_full = '1' then d_sh <= d_buf; d_full <= '0'; end if;
          end if;
        else
          d_timer <= d_timer - 1;
        end if;
      end if;

      if rd = '1' then f_irq <= '0'; end if;

      ----------------------------------------------------------------
      -- scritture della CPU
      ----------------------------------------------------------------
      if wr = '1' then
        case reg(4 downto 2) is
          when "000" | "001" =>                    -- onde quadre
            ch := 0; if reg(2) = '1' then ch := 1; end if;
            case reg(1 downto 0) is
              when "00" =>
                duty(ch) <= wd(7 downto 6); halt(ch) <= wd(5);
                constv(ch) <= wd(4); vol(ch) <= unsigned(wd(3 downto 0));
              when "01" =>
                sw_en(ch) <= wd(7); sw_per(ch) <= unsigned(wd(6 downto 4));
                sw_neg(ch) <= wd(3); sw_sh(ch) <= unsigned(wd(2 downto 0));
                sw_rel(ch) <= '1';
              when "10" => period(ch)(7 downto 0) <= unsigned(wd);
              when others =>
                period(ch)(10 downto 8) <= unsigned(wd(2 downto 0));
                seq(ch) <= "000"; e_start(ch) <= '1';
                if en(ch) = '1' then
                  length(ch) <= to_unsigned(LEN(to_integer(unsigned(wd(7 downto 3)))), 8);
                end if;
            end case;
          when "010" =>                            -- triangolo
            case reg(1 downto 0) is
              when "00" => halt(3) <= wd(7); lin_set <= unsigned(wd(6 downto 0));
              when "10" => t_period(7 downto 0) <= unsigned(wd);
              when "11" =>
                t_period(10 downto 8) <= unsigned(wd(2 downto 0));
                lin_rel <= '1';
                if en(3) = '1' then
                  length(3) <= to_unsigned(LEN(to_integer(unsigned(wd(7 downto 3)))), 8);
                end if;
              when others => null;
            end case;
          when "011" =>                            -- rumore
            case reg(1 downto 0) is
              when "00" => halt(2) <= wd(5); constv(2) <= wd(4); vol(2) <= unsigned(wd(3 downto 0));
              when "10" => n_mode <= wd(7); n_per <= unsigned(wd(3 downto 0));
              when "11" =>
                e_start(2) <= '1';
                if en(2) = '1' then
                  length(2) <= to_unsigned(LEN(to_integer(unsigned(wd(7 downto 3)))), 8);
                end if;
              when others => null;
            end case;
          when "100" =>                            -- campioni
            case reg(1 downto 0) is
              when "00" =>
                d_irq_en <= wd(7); d_loop <= wd(6); d_rate <= unsigned(wd(3 downto 0));
                if wd(7) = '0' then d_irq <= '0'; end if;
              when "01" => d_out <= unsigned(wd(6 downto 0));
              when "10" => d_start <= unsigned(wd);
              when others => d_len <= unsigned(wd);
            end case;
          when "101" =>
            if reg(1 downto 0) = "01" then         -- $4015
              en(0) <= wd(0); en(1) <= wd(1); en(3) <= wd(2); en(2) <= wd(3);
              if wd(0) = '0' then length(0) <= x"00"; end if;
              if wd(1) = '0' then length(1) <= x"00"; end if;
              if wd(2) = '0' then length(3) <= x"00"; end if;
              if wd(3) = '0' then length(2) <= x"00"; end if;
              d_irq <= '0';
              if wd(4) = '0' then
                d_left <= (others => '0');
              elsif d_left = 0 then
                d_addr <= '1' & d_start & "000000";
                d_left <= d_len & "0001";
              end if;
            elsif reg(1 downto 0) = "11" then      -- $4017
              fc_mode <= wd(7); fc_noirq <= wd(6); fc_wait <= "011";
              if wd(6) = '1' then f_irq <= '0'; end if;
            end if;
          when others => null;
        end case;
      end if;

      ----------------------------------------------------------------
      -- miscelazione: un passo per colpo di clock dopo ogni tick
      ----------------------------------------------------------------
      t1 <= tick; t2 <= t1; t3 <= t2; t4 <= t3; t5 <= t4;
      if t1 = '1' then
        for i in 0 to 2 loop
          level := e_lev(i);
          if constv(i) = '1' then level := vol(i); end if;
          if length(i) = 0 then level := x"0"; end if;
          if i = 0 then
            if mute(0) = '1' or duty_bit(duty(0), seq(0)) = '0' then level := x"0"; end if;
            o_p0 <= level;
          elsif i = 1 then
            if mute(1) = '1' or duty_bit(duty(1), seq(1)) = '0' then level := x"0"; end if;
            o_p1 <= level;
          else
            if lfsr(0) = '1' then level := x"0"; end if;
            o_n <= level;
          end if;
        end loop;
        if t_seq(4) = '0' then o_t <= not t_seq(3 downto 0);
        else o_t <= t_seq(3 downto 0); end if;
      end if;
      if t2 = '1' then
        ip <= ('0' & o_p0) + ('0' & o_p1);
        it <= resize(o_t & '0', 8) + resize(o_t, 8) + resize(o_n & '0', 8) + resize(d_out, 8);
      end if;
      if t3 = '1' then
        mp <= to_unsigned(MIX_P(to_integer(ip)), 16);
        mt <= to_unsigned(MIX_T(to_integer(it)), 16);
      end if;
      -- due passa-basso a 18 kHz, come il filtro d'uscita della console
      if t4 = '1' then
        lp1 <= lp1 + shift_right(signed(resize((('0' & mp) + ('0' & mt)) & x"00", 26)) - lp1, 4);
      end if;
      if t5 = '1' then
        lp2 <= lp2 + shift_right(lp1 - lp2, 4);
        div4 <= div4 + 1;
      end if;
      if t1 = '1' and div4 = 0 then
        -- toglie la componente continua (circa 35 Hz)
        dc <= dc + resize(shift_right(lp2, 8) - shift_right(dc, 11), 29);
        if shift_right(lp2, 8) - shift_right(dc, 11) > 32767 then sample <= x"7FFF";
        elsif shift_right(lp2, 8) - shift_right(dc, 11) < -32768 then sample <= x"8000";
        else sample <= std_logic_vector(resize(shift_right(lp2, 8) - shift_right(dc, 11), 16)); end if;
        tgl <= not tgl;
      end if;

      if rst = '1' then
        en <= (others => '0'); length <= (others => (others => '0'));
        d_left <= (others => '0'); d_full <= '0'; d_irq <= '0'; f_irq <= '0';
        d_mute <= '1'; d_out <= (others => '0'); fc <= (others => '0');
        fc_mode <= '0'; fc_noirq <= '0'; fc_wait <= "000";
      end if;
    end if;
  end process;

  sample_t <= tgl;
end architecture;
