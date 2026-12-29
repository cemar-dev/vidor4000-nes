-- NES mapper 0: CPU, memorie, DMA, controller e caricamento via SPI.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- Memoria della cartuccia, con contenuto iniziale (ROM di prova)
entity cart_ram is
  generic (AW : natural; INIT_FILE : string);
  port (
    clk   : in  std_logic;
    we    : in  std_logic;
    waddr : in  std_logic_vector(AW-1 downto 0);
    wdata : in  std_logic_vector(7 downto 0);
    raddr : in  std_logic_vector(AW-1 downto 0);
    q     : out std_logic_vector(7 downto 0));
end entity;

architecture rtl of cart_ram is
  type mem_t is array (0 to 2**AW-1) of std_logic_vector(7 downto 0);
  signal mem : mem_t;
  attribute ramstyle : string;
  attribute ramstyle of mem : signal is "M9K, no_rw_check";
  attribute ram_init_file : string;
  attribute ram_init_file of mem : signal is INIT_FILE;
begin
  process (clk) begin
    if rising_edge(clk) then
      if we = '1' then mem(to_integer(unsigned(waddr))) <= wdata; end if;
      q <= mem(to_integer(unsigned(raddr)));
    end if;
  end process;
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- Comandi SPI (modo 0, MSB per primo, un comando per ogni CS basso):
--   10 AH AL dati...  scrive la PRG (indirizzo 0000-7FFF)
--   20 AH AL dati...  scrive la CHR (indirizzo 0000-1FFF)
--   30 C              controllo: bit0 avvia, bit1 mirroring verticale, bit2 CHR-RAM
--                     con bit0 = 0 il NES resta fermo e la somma riparte da 0
--   40 P              pulsanti: A B Select Start Su Giu Sinistra Destra (bit 0-7)
--   50 xx xx xx       risponde 4E, poi la somma a 16 bit dei dati scritti
entity nes_core is
  port (
    clk, clk25 : in  std_logic;
    spi_cs_n, spi_sck, spi_mosi : in std_logic;
    spi_miso   : out std_logic;
    spi_oe     : out std_logic;
    r, g, b    : out std_logic_vector(7 downto 0);
    hs, vs, de : out std_logic;
    audio      : out std_logic_vector(15 downto 0);
    audio_t    : out std_logic);                  -- cambia a ogni campione
end entity;

architecture rtl of nes_core is
  -- SPI
  signal cs_s, ck_s : std_logic_vector(2 downto 0) := (others => '1');
  signal di_s       : std_logic_vector(1 downto 0) := (others => '0');
  signal bitn       : unsigned(2 downto 0) := (others => '0');
  signal byten      : unsigned(1 downto 0) := (others => '0');
  signal sh_in, sh_out, cmd : std_logic_vector(7 downto 0) := (others => '0');
  signal ld_a       : unsigned(15 downto 0) := (others => '0');
  signal ld_d       : std_logic_vector(7 downto 0) := (others => '0');
  signal ld_prg, ld_chr, ld_inc : std_logic := '0';
  signal sum        : unsigned(15 downto 0) := (others => '0');
  signal control    : std_logic_vector(2 downto 0) := "011";   -- all'accensione: ROM di prova
  signal pads       : std_logic_vector(7 downto 0) := (others => '0');

  -- CPU
  signal phase      : unsigned(4 downto 0) := (others => '0');
  signal ce         : std_logic := '0';
  signal cpu_rst_n  : std_logic := '0';
  signal ad         : std_logic_vector(23 downto 0);
  signal cpu_do     : std_logic_vector(7 downto 0);
  signal cpu_rw     : std_logic;
  signal din_q      : std_logic_vector(7 downto 0) := (others => '0');
  signal ad_q, ra   : std_logic_vector(15 downto 0) := (others => '0');
  signal do_q       : std_logic_vector(7 downto 0) := (others => '0');
  signal w_q        : std_logic := '0';
  signal nmi        : std_logic;
  signal nmi_n_q    : std_logic := '1';
  signal rst        : std_logic := '1';
  signal rstn_cnt   : unsigned(7 downto 0) := (others => '0');

  -- DMA degli sprite: 513 cicli di attesa, un byte ogni due
  signal dma, dma_now, dma_rd : std_logic := '0';
  signal rdy_q      : std_logic := '1';
  signal dma_pg     : std_logic_vector(7 downto 0) := (others => '0');
  signal dma_n      : unsigned(9 downto 0) := (others => '0');
  signal strobe     : std_logic := '0';

  -- chip sonoro
  signal a_tick, a_wr, a_rd, a_irq : std_logic;
  signal irq_n_q    : std_logic := '1';
  signal a_q        : std_logic_vector(7 downto 0);
  signal dmc_req, dmc_get, dmc_ack : std_logic := '0';
  signal dmc_a      : std_logic_vector(14 downto 0);
  signal pad_sh     : std_logic_vector(7 downto 0) := (others => '0');

  signal ram_we     : std_logic;
  signal ram_q, prg_q, lo_q, hi_q, ppu_q : std_logic_vector(7 downto 0);
  signal p_wr, p_rd : std_logic;
  signal p_reg      : std_logic_vector(2 downto 0);
  signal p_wd       : std_logic_vector(7 downto 0);
  signal chr_a, chr_wx : std_logic_vector(11 downto 0);
  signal chr_we, we_lo, we_hi : std_logic;
  signal chr_wa, cwa : std_logic_vector(12 downto 0);
  signal cwd        : std_logic_vector(7 downto 0);
begin
  --------------------------------------------------------------------------
  -- Ricevitore SPI, campionato a 50 MHz
  --------------------------------------------------------------------------
  spi_oe   <= not cs_s(1);
  spi_miso <= sh_out(7);

  process (clk)
    variable rx : std_logic_vector(7 downto 0);
  begin
    if rising_edge(clk) then
      cs_s <= cs_s(1 downto 0) & spi_cs_n;
      ck_s <= ck_s(1 downto 0) & spi_sck;
      di_s <= di_s(0) & spi_mosi;
      ld_prg <= '0'; ld_chr <= '0';
      if ld_prg = '1' or ld_chr = '1' then
        ld_a <= ld_a + 1; sum <= sum + unsigned(ld_d);
      end if;

      if cs_s(1) = '1' then
        bitn <= "000"; byten <= "00"; sh_out <= x"00";
      elsif ck_s(2 downto 1) = "01" then              -- fronte di salita
        rx := sh_in(6 downto 0) & di_s(1);
        sh_in <= rx;
        bitn <= bitn + 1;
        if bitn = 7 then
          if byten /= 3 then byten <= byten + 1; end if;
          if byten = 0 then
            cmd <= rx;
            if rx = x"50" then sh_in <= x"00"; end if;
          else
            case cmd is
              when x"10" | x"20" =>
                if byten = 1 then ld_a(15 downto 8) <= unsigned(rx);
                elsif byten = 2 then ld_a(7 downto 0) <= unsigned(rx);
                else
                  ld_d <= rx;
                  if cmd = x"10" then ld_prg <= '1'; else ld_chr <= '1'; end if;
                end if;
              when x"30" =>
                if byten = 1 then
                  control <= rx(2 downto 0);
                  if rx(0) = '0' then sum <= x"0000"; end if;
                end if;
              when x"40" =>
                if byten = 1 then pads <= rx; end if;
              when others => null;
            end case;
          end if;
        end if;
      elsif ck_s(2 downto 1) = "10" then              -- fronte di discesa
        sh_out <= sh_out(6 downto 0) & '0';
        if bitn = 0 and cmd = x"50" then
          case byten is
            when "01"   => sh_out <= x"4E";
            when "10"   => sh_out <= std_logic_vector(sum(15 downto 8));
            when others => sh_out <= std_logic_vector(sum(7 downto 0));
          end case;
        end if;
      end if;
    end if;
  end process;

  --------------------------------------------------------------------------
  -- Memorie
  --------------------------------------------------------------------------
  prg : entity work.cart_ram generic map (15, "prg.mif")
    port map (clk, ld_prg, std_logic_vector(ld_a(14 downto 0)), ld_d, ra(14 downto 0), prg_q);

  cwa <= std_logic_vector(ld_a(12 downto 0)) when ld_chr = '1' else chr_wa;
  cwd <= ld_d when ld_chr = '1' else p_wd;
  chr_wx <= cwa(12 downto 4) & cwa(2 downto 0);
  we_lo <= (ld_chr or chr_we) and not cwa(3);
  we_hi <= (ld_chr or chr_we) and cwa(3);
  chr0 : entity work.cart_ram generic map (12, "chr_lo.mif")
    port map (clk, we_lo, chr_wx, cwd, chr_a, lo_q);
  chr1 : entity work.cart_ram generic map (12, "chr_hi.mif")
    port map (clk, we_hi, chr_wx, cwd, chr_a, hi_q);

  ram_we <= '1' when phase = 9 and w_q = '1' and ad_q(15 downto 13) = "000" else '0';
  wram : entity work.nes_ram generic map (11, 8)
    port map (clk, ram_we, ad_q(10 downto 0), do_q, clk, ra(10 downto 0), ram_q);

  --------------------------------------------------------------------------
  -- CPU a 1,79 MHz e bus. Ogni ciclo dura 28 colpi di clock:
  --   8 uscite della CPU registrate, 9 scrittura, 10-11 lettura, 27 avanza
  --------------------------------------------------------------------------
  cpu : entity work.T65
    port map (Mode => "00", BCD_en => '0', Res_n => cpu_rst_n, Enable => ce, Clk => clk,
              Rdy => rdy_q, IRQ_n => irq_n_q, NMI_n => nmi_n_q,
              R_W_n => cpu_rw, A => ad, DI => din_q, DO => cpu_do);

  p_wr  <= '1' when (phase = 9 and w_q = '1' and ad_q(15 downto 13) = "001")
                 or (phase = 12 and dma_rd = '1') else '0';
  p_rd  <= '1' when phase = 11 and w_q = '0' and dma_now = '0'
                and ra(15 downto 13) = "001" else '0';
  p_reg <= "100" when phase = 12 else ad_q(2 downto 0) when phase = 9 else ra(2 downto 0);
  p_wd  <= din_q when phase = 12 else do_q;

  process (clk) begin
    if rising_edge(clk) then
      ce <= '0';
      if phase = 27 then phase <= (others => '0'); else phase <= phase + 1; end if;
      if phase = 26 then ce <= '1'; end if;

      if strobe = '1' then pad_sh <= pads; end if;

      case to_integer(phase) is
        when 8 =>
          ad_q <= ad(15 downto 0); do_q <= cpu_do; w_q <= not cpu_rw;
          nmi_n_q <= not nmi; irq_n_q <= not a_irq; cpu_rst_n <= not rst;
        when 9 =>
          dma_now <= dma; dma_rd <= '0'; rdy_q <= not dma;
          ra <= ad_q;
          if dma = '1' and dma_n(9) = '0' and dma_n(0) = '1' then
            dma_rd <= '1';
            ra <= dma_pg & std_logic_vector(dma_n(8 downto 1));
          end if;
          if w_q = '1' and ad_q = x"4014" then
            dma <= '1'; dma_pg <= do_q; dma_n <= (others => '0');
          end if;
          if w_q = '1' and ad_q = x"4016" then strobe <= do_q(0); end if;
        when 11 =>
          case ra(15 downto 13) is
            when "000"  => din_q <= ram_q;
            when "001"  => din_q <= ppu_q;
            when "010"  =>
              din_q <= x"00";
              if ra(12 downto 1) = x"00B" then         -- $4016 / $4017
                din_q <= x"40";
                if ra(0) = '0' and w_q = '0' and dma_now = '0' then
                  din_q(0) <= pad_sh(0);
                  if strobe = '0' then pad_sh <= '1' & pad_sh(7 downto 1); end if;
                end if;
              elsif ra(12 downto 0) = '0' & x"015" then
                din_q <= a_q;
              end if;
            when "011"  => din_q <= x"00";
            when others => din_q <= prg_q;
          end case;
          if w_q = '1' then din_q <= do_q; end if;
        when 12 =>
          if dma_now = '1' then
            dma_n <= dma_n + 1;
            if dma_n = 512 then dma <= '0'; end if;
          end if;
        -- i campioni sonori si leggono quando la CPU non usa la memoria
        when 14 =>
          dmc_get <= dmc_req;
          if dmc_req = '1' then ra <= '1' & dmc_a; end if;
        when others => null;
      end case;

      -- reset prolungato dopo il caricamento
      if control(0) = '0' then
        rstn_cnt <= (others => '0'); rst <= '1';
      elsif rstn_cnt /= 255 then
        rstn_cnt <= rstn_cnt + 1;
      else
        rst <= '0';
      end if;
      if rst = '1' then dma <= '0'; dma_now <= '0'; dma_rd <= '0'; rdy_q <= '1'; strobe <= '0'; end if;
    end if;
  end process;

  a_tick <= '1' when phase = 20 else '0';
  a_wr   <= '1' when phase = 9 and w_q = '1' and ad_q(15 downto 5) = x"40" & "000" else '0';
  a_rd   <= '1' when phase = 11 and w_q = '0' and dma_now = '0' and ra = x"4015" else '0';
  dmc_ack <= '1' when phase = 16 and dmc_get = '1' else '0';

  apu : entity work.nes_apu
    port map (clk, rst, a_tick, a_wr, a_rd, ad_q(4 downto 0), do_q, a_q, a_irq,
              dmc_req, dmc_a, dmc_ack, prg_q, audio, audio_t);

  ppu : entity work.nes_ppu
    port map (clk, clk25, rst, control(1), control(2), p_wr, p_rd, p_reg, p_wd, ppu_q, nmi,
              chr_a, lo_q, hi_q, chr_we, chr_wa, r, g, b, hs, vs, de);
end architecture;
