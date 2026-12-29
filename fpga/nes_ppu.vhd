-- PPU del NES per Vidor 4000: una riga alla volta in un line buffer,
-- con uscita 640x480 a pixel raddoppiati (512x480 centrati).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- RAM con una porta di scrittura e una di lettura, a clock distinti
entity nes_ram is
  generic (AW, DW : natural);
  port (
    wclk  : in  std_logic;
    we    : in  std_logic;
    waddr : in  std_logic_vector(AW-1 downto 0);
    wdata : in  std_logic_vector(DW-1 downto 0);
    rclk  : in  std_logic;
    raddr : in  std_logic_vector(AW-1 downto 0);
    q     : out std_logic_vector(DW-1 downto 0) := (others => '0'));
end entity;

architecture rtl of nes_ram is
  type mem_t is array (0 to 2**AW-1) of std_logic_vector(DW-1 downto 0);
  signal mem : mem_t := (others => (others => '0'));
  attribute ramstyle : string;
  attribute ramstyle of mem : signal is "M9K, no_rw_check";
begin
  process (wclk) begin
    if rising_edge(wclk) then
      if we = '1' then mem(to_integer(unsigned(waddr))) <= wdata; end if;
    end if;
  end process;
  process (rclk) begin
    if rising_edge(rclk) then q <= mem(to_integer(unsigned(raddr))); end if;
  end process;
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity nes_ppu is
  port (
    clk      : in  std_logic;                      -- 50 MHz
    clk25    : in  std_logic;                      -- 25 MHz, stesso PLL
    rst      : in  std_logic;
    mirror   : in  std_logic_vector(1 downto 0);   -- 00/01 unica, 10 verticale, 11 orizzontale
    chr_ram  : in  std_logic;                      -- la CPU puo' scrivere la grafica
    -- registri $2000-$2007
    p_wr     : in  std_logic;
    p_rd     : in  std_logic;
    p_reg    : in  std_logic_vector(2 downto 0);
    p_wd     : in  std_logic_vector(7 downto 0);
    p_q      : out std_logic_vector(7 downto 0);
    nmi      : out std_logic;
    -- memoria grafica, due piani letti insieme
    chr_a    : out std_logic_vector(11 downto 0);
    chr_lo   : in  std_logic_vector(7 downto 0);
    chr_hi   : in  std_logic_vector(7 downto 0);
    chr_we   : out std_logic;
    chr_wa   : out std_logic_vector(12 downto 0);
    -- grafica nella SDRAM (chr_x = 1): richiesta e attesa della risposta
    chr_x    : in  std_logic;
    chr_req  : out std_logic;
    chr_rdy  : in  std_logic;
    cpu_req  : out std_logic;                      -- lettura di $2007
    cpu_a    : out std_logic_vector(12 downto 0);
    cpu_rdy  : in  std_logic;
    cpu_q    : in  std_logic_vector(7 downto 0);
    -- video
    r, g, b  : out std_logic_vector(7 downto 0);
    hs, vs, de : out std_logic);
end entity;

architecture rtl of nes_ppu is
  -- registri interni
  signal ctrl, mask : std_logic_vector(7 downto 0) := (others => '0');
  signal v, t       : unsigned(14 downto 0) := (others => '0');
  signal fx         : unsigned(2 downto 0) := (others => '0');
  signal w          : std_logic := '0';
  signal vbl, hit, ovf : std_logic := '0';
  signal oam_ad     : unsigned(7 downto 0) := (others => '0');
  signal rbuf       : std_logic_vector(7 downto 0) := (others => '0');
  signal rd_req, rd_got, rd_nt, rd_a3 : std_logic := '0';
  signal rd_v       : unsigned(13 downto 0) := (others => '0');

  type pal_t is array (0 to 31) of std_logic_vector(5 downto 0);
  signal pal : pal_t := (others => "001111");

  function pal_i(a : unsigned(4 downto 0)) return integer is
  begin
    if a(1 downto 0) = "00" then return to_integer('0' & a(3 downto 0)); end if;
    return to_integer(a);
  end function;

  function next_row(a : unsigned(14 downto 0)) return unsigned is
    variable x : unsigned(14 downto 0) := a;
  begin
    x(14 downto 12) := a(14 downto 12) + 1;
    if a(14 downto 12) = 7 then
      if a(9 downto 5) = 29 then
        x(9 downto 5) := "00000"; x(11) := not a(11);
      else
        x(9 downto 5) := a(9 downto 5) + 1;
      end if;
    end if;
    return x;
  end function;

  -- tempi video
  signal hc, vc     : unsigned(9 downto 0) := (others => '0');
  signal hz, hz_d   : std_logic := '0';
  signal lt         : unsigned(11 downto 0) := (others => '0');

  -- disegno della riga
  type state_t is (IDLE, EV_A, EV_B, SP_0, SP_1, SP_2, SP_3, SP_4, SP_5, SP_PX,
                   BG_0, BG_1, BG_2, BG_3, BG_PX, BG_END, FILL);
  signal st         : state_t := IDLE;
  signal ly         : unsigned(7 downto 0) := (others => '0');
  signal rv         : unsigned(14 downto 0) := (others => '0');
  signal rfx        : unsigned(2 downto 0) := (others => '0');
  signal n          : unsigned(5 downto 0) := (others => '0');
  signal cnt, k     : unsigned(3 downto 0) := (others => '0');
  type idx_t is array (0 to 7) of unsigned(5 downto 0);
  type row_t is array (0 to 7) of unsigned(3 downto 0);
  signal s_idx      : idx_t := (others => (others => '0'));
  signal s_row      : row_t := (others => (others => '0'));
  signal s_tile, s_attr, s_x : std_logic_vector(7 downto 0) := (others => '0');
  signal sh_lo, sh_hi : std_logic_vector(7 downto 0) := (others => '0');
  signal px         : unsigned(2 downto 0) := (others => '0');
  signal tile_n     : unsigned(5 downto 0) := (others => '0');
  signal tile       : std_logic_vector(7 downto 0) := (others => '0');
  signal at_pal     : std_logic_vector(1 downto 0) := (others => '0');

  -- pixel in uscita dal passo di sfondo
  signal e_on       : std_logic := '0';
  signal e_x        : unsigned(7 downto 0) := (others => '0');
  signal e_bg       : std_logic_vector(3 downto 0) := (others => '0');
  signal hit_p      : std_logic := '0';
  signal hit_t      : unsigned(11 downto 0) := (others => '0');

  signal nt_we      : std_logic;
  signal nt_wa, nt_ra : std_logic_vector(10 downto 0);
  signal nt_q       : std_logic_vector(7 downto 0);
  signal oam_we     : std_logic;
  signal oam_ra     : std_logic_vector(7 downto 0);
  signal oam_q      : std_logic_vector(7 downto 0);
  signal sb_we      : std_logic;
  signal sb_wa, sb_ra : std_logic_vector(7 downto 0);
  signal sb_wd, sb_q : std_logic_vector(6 downto 0);   -- sprite0, dietro, tavolozza, colore
  signal lb_wa, lb_ra : std_logic_vector(8 downto 0);
  signal lb_wd, lb_q : std_logic_vector(5 downto 0);
  signal spr_px     : std_logic_vector(1 downto 0);
  signal spr_x      : unsigned(8 downto 0);
  signal bg_x       : signed(9 downto 0);
  signal tile_px    : unsigned(8 downto 0);
  signal bg_on, sp_on, front : std_logic;
  signal p_idx      : unsigned(4 downto 0);

  function nt_map(a : unsigned(13 downto 0); m : std_logic_vector(1 downto 0)) return std_logic_vector is
  begin
    case m is
      when "10"   => return a(10) & std_logic_vector(a(9 downto 0));
      when "11"   => return a(11) & std_logic_vector(a(9 downto 0));
      when others => return m(0) & std_logic_vector(a(9 downto 0));
    end case;
  end function;

  signal is_pal : std_logic;

  -- video, dominio a 25 MHz
  signal de1, hs1, vs1, in1 : std_logic := '0';
  signal hx : unsigned(9 downto 0);
  type rgb_t is array (0 to 63) of std_logic_vector(23 downto 0);
  constant RGB : rgb_t := (
    x"666666", x"002A88", x"1412A7", x"3B00A4", x"5C007E", x"6E0040", x"6C0600", x"561D00",
    x"333500", x"0B4800", x"005200", x"004F08", x"00404D", x"000000", x"000000", x"000000",
    x"ADADAD", x"155FD9", x"4240FF", x"7527FE", x"A01ACC", x"B71E7B", x"B53120", x"994E00",
    x"6B6D00", x"388700", x"0C9300", x"008F32", x"007C8D", x"000000", x"000000", x"000000",
    x"FFFEFF", x"64B0FF", x"9290FF", x"C676FF", x"F36AFF", x"FE6ECC", x"FE8170", x"EA9E22",
    x"BCBE00", x"88D800", x"5CE430", x"45E082", x"48CDDE", x"4F4F4F", x"000000", x"000000",
    x"FFFEFF", x"C0DFFF", x"D3D2FF", x"E8C8FF", x"FBC2FF", x"FEC4EA", x"FECCC5", x"F7D8A5",
    x"E4E594", x"CFEF96", x"BDF4AB", x"B3F3CC", x"B5EBF2", x"B8B8B8", x"000000", x"000000");
begin
  --------------------------------------------------------------------------
  -- Memorie
  --------------------------------------------------------------------------
  is_pal <= '1' when v(13 downto 8) = "111111" else '0';

  nt_we <= p_wr when p_reg = "111" and v(13) = '1' and is_pal = '0' else '0';
  nt_wa <= nt_map(v(13 downto 0), mirror);
  ntram : entity work.nes_ram generic map (11, 8)
    port map (clk, nt_we, nt_wa, p_wd, clk, nt_ra, nt_q);

  chr_we <= p_wr and chr_ram when p_reg = "111" and v(13) = '0' else '0';
  chr_wa <= std_logic_vector(v(12 downto 0));
  chr_req <= '1' when st = SP_4 or st = BG_2 else '0';
  cpu_req <= '1' when rd_req = '1' and (st = IDLE or st = FILL) and rd_v(13) = '0' else '0';
  cpu_a   <= std_logic_vector(rd_v(12 downto 0));

  oam_we <= p_wr when p_reg = "100" else '0';
  oamram : entity work.nes_ram generic map (8, 8)
    port map (clk, oam_we, std_logic_vector(oam_ad), p_wd, clk, oam_ra, oam_q);

  sprbuf : entity work.nes_ram generic map (8, 7)
    port map (clk, sb_we, sb_wa, sb_wd, clk, sb_ra, sb_q);

  linebuf : entity work.nes_ram generic map (9, 6)
    port map (clk, e_on, lb_wa, lb_wd, clk25, lb_ra, lb_q);

  -- lettura nametable / attributi / richiesta della CPU
  process (st, rv, rd_v, mirror) begin
    case st is
      when BG_0 =>
        nt_ra <= nt_map("10" & rv(11 downto 0), mirror);
      when BG_1 =>
        nt_ra <= nt_map("10" & rv(11 downto 10) & "1111" & rv(9 downto 7) & rv(4 downto 2), mirror);
      when others =>
        nt_ra <= nt_map(rd_v, mirror);
    end case;
  end process;

  process (st, ctrl, s_tile, s_attr, s_row, k, nt_q, tile, rv, rd_v)
    variable row : unsigned(3 downto 0);
  begin
    row := s_row(to_integer(k(2 downto 0)));
    if s_attr(7) = '1' then row := not row; end if;
    case st is
      when SP_4 =>
        if ctrl(5) = '1' then
          chr_a <= s_tile(0) & s_tile(7 downto 1) & std_logic_vector(row);
        else
          chr_a <= ctrl(3) & s_tile & std_logic_vector(row(2 downto 0));
        end if;
      when BG_2 =>
        chr_a <= ctrl(4) & tile & std_logic_vector(rv(14 downto 12));
      when others =>
        chr_a <= std_logic_vector(rd_v(12 downto 4)) & std_logic_vector(rd_v(2 downto 0));
    end case;
  end process;

  process (st, n, k, s_idx)
    variable i : std_logic_vector(5 downto 0);
  begin
    i := std_logic_vector(s_idx(to_integer(k(2 downto 0))));
    case st is
      when SP_0   => oam_ra <= i & "01";
      when SP_1   => oam_ra <= i & "10";
      when SP_2   => oam_ra <= i & "11";
      when others => oam_ra <= std_logic_vector(n) & "00";
    end case;
  end process;

  --------------------------------------------------------------------------
  -- Composizione del pixel
  --------------------------------------------------------------------------
  spr_px <= sh_hi(7) & sh_lo(7);
  spr_x  <= unsigned('0' & s_x) + px;
  tile_px <= tile_n & px;
  bg_x   <= signed(resize(tile_px, 10)) - signed(resize(rfx, 10));
  sb_ra  <= std_logic_vector(bg_x(7 downto 0));

  process (st, spr_px, spr_x, s_idx, k, s_attr, e_on, e_x) begin
    if st = SP_PX then
      sb_wa <= std_logic_vector(spr_x(7 downto 0));
      sb_wd <= '0' & s_attr(5) & '0' & s_attr(1 downto 0) & spr_px;
      if s_idx(to_integer(k(2 downto 0))) = 0 then sb_wd(6) <= '1'; end if;
      sb_we <= (spr_px(0) or spr_px(1)) and not spr_x(8);
    else                                     -- pulizia per la riga seguente
      sb_wa <= std_logic_vector(e_x);
      sb_wd <= (others => '0');
      sb_we <= e_on;
    end if;
  end process;

  bg_on <= (e_bg(0) or e_bg(1)) and mask(3) when e_x > 7 or mask(1) = '1' else '0';
  sp_on <= (sb_q(0) or sb_q(1)) and mask(4) when e_x > 7 or mask(2) = '1' else '0';
  front <= sp_on and (not sb_q(5) or not bg_on);
  p_idx <= '1' & unsigned(sb_q(3 downto 0)) when front = '1' else
           '0' & unsigned(e_bg) when bg_on = '1' else "00000";
  lb_wa <= ly(0) & std_logic_vector(e_x);
  lb_wd <= pal(pal_i(p_idx)) and "110000" when mask(0) = '1' else pal(pal_i(p_idx));

  --------------------------------------------------------------------------
  -- Registri visti dalla CPU
  --------------------------------------------------------------------------
  process (p_reg, vbl, hit, ovf, is_pal, pal, v, rbuf) begin
    case p_reg is
      when "010" => p_q <= vbl & hit & ovf & "00000";
      when "111" =>
        if is_pal = '1' then p_q <= "00" & pal(pal_i(v(4 downto 0)));
        else p_q <= rbuf; end if;
      when others => p_q <= x"00";
    end case;
  end process;
  nmi <= vbl and ctrl(7);

  process (clk)
    variable nv   : unsigned(14 downto 0);
    variable step : unsigned(14 downto 0);
    variable d    : unsigned(8 downto 0);
    variable draw : std_logic;
    variable quad : std_logic_vector(1 downto 0);
  begin
    if rising_edge(clk) then
      ------------------------------------------------------------------
      -- disegno
      ------------------------------------------------------------------
      e_on <= '0';
      rd_got <= '0';
      lt <= lt + 1;
      draw := mask(3) or mask(4);

      if hit_p = '1' and lt >= hit_t then
        hit <= '1'; hit_p <= '0';
      end if;

      -- lettura di $2007, quando le memorie non servono al disegno
      if rd_req = '1' and (st = IDLE or st = FILL) then
        rd_req <= '0'; rd_got <= rd_v(13) or not chr_x;
        rd_nt <= rd_v(13); rd_a3 <= rd_v(3);
      end if;

      case st is
        when IDLE => null;
        when EV_A => st <= EV_B;
        when EV_B =>
          d := ('0' & ly) - 1 - unsigned('0' & oam_q);
          if d < 8 or (ctrl(5) = '1' and d < 16) then
            if cnt < 8 then
              s_idx(to_integer(cnt(2 downto 0))) <= n;
              s_row(to_integer(cnt(2 downto 0))) <= d(3 downto 0);
              cnt <= cnt + 1; k <= cnt;
            else
              ovf <= '1';
            end if;
          end if;
          n <= n + 1;
          st <= EV_A;
          if n = 63 then st <= SP_0; end if;
        when SP_0 =>
          st <= SP_1;
          if cnt = 0 then st <= BG_0; end if;
        when SP_1 => s_tile <= oam_q; st <= SP_2;
        when SP_2 => s_attr <= oam_q; st <= SP_3;
        when SP_3 => s_x <= oam_q; st <= SP_4;
        when SP_4 => st <= SP_5;
        when SP_5 =>
          px <= "000";
          for i in 0 to 7 loop
            if s_attr(6) = '1' then
              sh_lo(i) <= chr_lo(7-i); sh_hi(i) <= chr_hi(7-i);
            else
              sh_lo(i) <= chr_lo(i); sh_hi(i) <= chr_hi(i);
            end if;
          end loop;
          if chr_x = '0' or chr_rdy = '1' then st <= SP_PX; end if;
        when SP_PX =>
          sh_lo <= sh_lo(6 downto 0) & '0'; sh_hi <= sh_hi(6 downto 0) & '0';
          px <= px + 1;
          if px = 7 then
            k <= k - 1; st <= SP_0;
            if k = 0 then st <= BG_0; end if;
          end if;

        when BG_0 => st <= BG_1;
        when BG_1 => tile <= nt_q; st <= BG_2;
        when BG_2 =>
          quad := rv(6) & rv(1);
          case quad is
            when "00"   => at_pal <= nt_q(1 downto 0);
            when "01"   => at_pal <= nt_q(3 downto 2);
            when "10"   => at_pal <= nt_q(5 downto 4);
            when others => at_pal <= nt_q(7 downto 6);
          end case;
          st <= BG_3;
        when BG_3 =>
          sh_lo <= chr_lo; sh_hi <= chr_hi; px <= "000";
          if chr_x = '0' or chr_rdy = '1' then st <= BG_PX; end if;
        when BG_PX =>
          sh_lo <= sh_lo(6 downto 0) & '0'; sh_hi <= sh_hi(6 downto 0) & '0';
          if bg_x >= 0 and bg_x < 256 then e_on <= '1'; end if;
          e_x <= unsigned(bg_x(7 downto 0));
          e_bg <= at_pal & sh_hi(7) & sh_lo(7);
          px <= px + 1;
          if px = 7 then
            if rv(4 downto 0) = 31 then
              rv(4 downto 0) <= "00000"; rv(10) <= not rv(10);
            else
              rv(4 downto 0) <= rv(4 downto 0) + 1;
            end if;
            tile_n <= tile_n + 1;
            st <= BG_0;
            if tile_n = 32 then st <= BG_END; end if;
          end if;
        when BG_END => st <= IDLE;
        when FILL =>                       -- schermo spento: solo colore di fondo
          e_on <= '1'; e_x <= tile_px(7 downto 0); e_bg <= "0000";
          px <= px + 1;
          if px = 7 then
            tile_n <= tile_n + 1;
            if tile_n = 31 then st <= BG_END; end if;
          end if;
      end case;

      if e_on = '1' and bg_on = '1' and sp_on = '1' and sb_q(6) = '1'
         and e_x /= 255 and hit = '0' and hit_p = '0' then
        hit_p <= '1';                       -- visibile alla CPU quando ci arriva il pennello
        hit_t <= (('0' & e_x) & "000") + e_x;
      end if;

      if rd_got = '1' then
        if rd_nt = '1' then rbuf <= nt_q;
        elsif rd_a3 = '1' then rbuf <= chr_hi;
        else rbuf <= chr_lo; end if;
      end if;
      if cpu_rdy = '1' then rbuf <= cpu_q; end if;

      ------------------------------------------------------------------
      -- accessi della CPU
      ------------------------------------------------------------------
      step := to_unsigned(1, 15);
      if ctrl(2) = '1' then step := to_unsigned(32, 15); end if;

      if p_wr = '1' then
        case p_reg is
          when "000" => ctrl <= p_wd; t(11 downto 10) <= unsigned(p_wd(1 downto 0));
          when "001" => mask <= p_wd;
          when "011" => oam_ad <= unsigned(p_wd);
          when "100" => oam_ad <= oam_ad + 1;
          when "101" =>
            w <= not w;
            if w = '0' then
              t(4 downto 0) <= unsigned(p_wd(7 downto 3)); fx <= unsigned(p_wd(2 downto 0));
            else
              t(14 downto 12) <= unsigned(p_wd(2 downto 0));
              t(9 downto 5) <= unsigned(p_wd(7 downto 3));
            end if;
          when "110" =>
            w <= not w;
            if w = '0' then
              t(14 downto 8) <= '0' & unsigned(p_wd(5 downto 0));
            else
              t(7 downto 0) <= unsigned(p_wd);
              v <= t(14 downto 8) & unsigned(p_wd);
            end if;
          when "111" =>
            if is_pal = '1' then pal(pal_i(v(4 downto 0))) <= p_wd(5 downto 0); end if;
            v <= v + step;
          when others => null;
        end case;
      end if;

      if p_rd = '1' then
        if p_reg = "010" then
          vbl <= '0'; w <= '0';
        elsif p_reg = "111" then
          rd_req <= '1'; rd_v <= v(13 downto 0);
          v <= v + step;
        end if;
      end if;

      ------------------------------------------------------------------
      -- inizio riga: la riga y si disegna mentre si mostra la y-1
      ------------------------------------------------------------------
      hz <= '0';
      if hc = 0 then hz <= '1'; end if;
      hz_d <= hz;
      if hz = '1' and hz_d = '0' then
        if vc = 480 then vbl <= '1'; end if;
        if vc = 521 then vbl <= '0'; hit <= '0'; ovf <= '0'; hit_p <= '0'; end if;
        if vc = 523 or (vc(0) = '0' and vc <= 476) then
          nv := v;
          if vc = 523 then
            ly <= x"00";
            if draw = '1' then nv := t; end if;
          else
            ly <= vc(8 downto 1) + 1;
            if draw = '1' then
              nv := next_row(v);
              nv(10) := t(10); nv(4 downto 0) := t(4 downto 0);
            end if;
          end if;
          -- a schermo spento v e' solo della CPU: riscriverlo qui farebbe
          -- perdere l'avanzamento di una scrittura a $2007 nello stesso clock
          if draw = '1' and not (p_wr = '1' and p_reg = "110" and w = '1') then v <= nv; end if;
          rv <= nv; rfx <= fx;
          lt <= (others => '0');
          n <= (others => '0'); cnt <= (others => '0'); tile_n <= (others => '0');
          px <= "000";
          if draw = '0' then st <= FILL;
          elsif vc = 523 then st <= BG_0;
          else st <= EV_A; end if;
        end if;
      end if;

      if rst = '1' then
        ctrl <= x"00"; mask <= x"00"; w <= '0'; vbl <= '0'; hit <= '0'; hit_p <= '0';
      end if;
    end if;
  end process;

  --------------------------------------------------------------------------
  -- Uscita video a 25 MHz: 800x525
  --------------------------------------------------------------------------
  hx <= hc - 64;
  lb_ra <= vc(1) & std_logic_vector(hx(8 downto 1));

  process (clk25)
    variable c : std_logic_vector(23 downto 0);
  begin
    if rising_edge(clk25) then
      if hc = 799 then
        hc <= (others => '0');
        if vc = 524 then vc <= (others => '0'); else vc <= vc + 1; end if;
      else
        hc <= hc + 1;
      end if;
      de1 <= '0'; in1 <= '0'; hs1 <= '1'; vs1 <= '1';
      if hc < 640 and vc < 480 then
        de1 <= '1';
        if hc >= 64 and hc < 576 then in1 <= '1'; end if;
      end if;
      if hc >= 656 and hc < 752 then hs1 <= '0'; end if;
      if vc = 490 or vc = 491 then vs1 <= '0'; end if;

      de <= de1; hs <= hs1; vs <= vs1;
      c := RGB(to_integer(unsigned(lb_q)));
      if in1 = '0' then c := (others => '0'); end if;
      r <= c(23 downto 16); g <= c(15 downto 8); b <= c(7 downto 0);
    end if;
  end process;
end architecture;
