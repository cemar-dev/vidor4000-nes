-- NES: CPU, memorie, DMA, controller e caricamento via SPI.
-- I giochi piccoli stanno nella memoria interna, quelli grandi nella SDRAM.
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
--   11 A2 A1 A0 dati  scrive la SDRAM: 000000 PRG, 200000 CHR, 400000 RAM $6000
--   70 A2 A1 A0 xx    poi rilegge la SDRAM, un byte alla volta
--   60 P G F          banchi PRG - 1, banchi CHR da 4 KB - 1, opzioni:
--                     bit0 MMC1, bit1 PRG in SDRAM, bit2 CHR in SDRAM, bit3 RAM a $6000,
--                     bit4 UxROM, bit5 CNROM
entity nes_core is
  port (
    clk, clk25 : in  std_logic;
    spi_cs_n, spi_sck, spi_mosi : in std_logic;
    spi_miso   : out std_logic;
    spi_oe     : out std_logic;
    r, g, b    : out std_logic_vector(7 downto 0);
    hs, vs, de : out std_logic;
    audio      : out std_logic_vector(15 downto 0);
    audio_t    : out std_logic;                   -- cambia a ogni campione
    -- SDRAM a turni: sd_slot cambia all'inizio di ogni turno
    sd_slot    : out std_logic;
    sd_rd, sd_wr : out std_logic;
    sd_a       : out std_logic_vector(21 downto 0);
    sd_d       : out std_logic_vector(15 downto 0);
    sd_be      : out std_logic_vector(1 downto 0);
    sd_q       : in  std_logic_vector(15 downto 0));
end entity;

architecture rtl of nes_core is
  -- SPI
  signal cs_s, ck_s : std_logic_vector(2 downto 0) := (others => '1');
  signal di_s       : std_logic_vector(1 downto 0) := (others => '0');
  signal bitn       : unsigned(2 downto 0) := (others => '0');
  signal byten      : unsigned(2 downto 0) := (others => '0');
  signal sh_in, sh_out, cmd : std_logic_vector(7 downto 0) := (others => '0');
  signal ld_a       : unsigned(23 downto 0) := (others => '0');
  signal ld_d       : std_logic_vector(7 downto 0) := (others => '0');
  signal ld_prg, ld_chr, ld_ext : std_logic := '0';
  signal lx_wr, lx_rd : std_logic := '0';          -- richieste alla SDRAM
  signal lx_a       : unsigned(22 downto 0) := (others => '0');
  signal lx_q       : std_logic_vector(7 downto 0) := (others => '0');
  signal prg_mask, chr_mask : std_logic_vector(4 downto 0) := "00001";
  signal opt        : std_logic_vector(5 downto 0) := "000000";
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

  -- mapper e SDRAM
  signal w_last     : std_logic := '0';
  signal m_any, m_wr, m_hi : std_logic;
  signal prg_b, chr_b0, chr_b1, chr_bd, chr_bw, chr_bc : std_logic_vector(4 downto 0);
  signal mirror     : std_logic_vector(1 downto 0);
  signal slot, slot_d, lane : std_logic := '0';
  signal srd, swr   : std_logic := '0';
  signal a_run      : std_logic := '0';              -- lettura della CPU in corso
  type who_t is (NONE, DMC, DRAW, CPU7, LOAD);
  signal who, next_who : who_t := NONE;              -- chi usa gli altri due turni
  signal dr_pend, c7_pend, dr_rdy, c7_rdy : std_logic := '0';
  signal dr_a       : std_logic_vector(15 downto 0) := (others => '0');
  signal c7_a       : std_logic_vector(12 downto 0) := (others => '0');
  signal x_lo, x_hi, c7_q : std_logic_vector(7 downto 0) := (others => '0');
  signal sd_b       : std_logic_vector(7 downto 0);
  signal lo_m, hi_m : std_logic_vector(7 downto 0);
  signal dr_req, c7_req : std_logic;
  signal c7_ra      : std_logic_vector(12 downto 0);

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
  signal chr_a, chr_am, chr_wx : std_logic_vector(11 downto 0);
  signal dmc_xack   : std_logic;
  signal dmc_d      : std_logic_vector(7 downto 0);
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
      ld_prg <= '0'; ld_chr <= '0'; ld_ext <= '0';
      if ld_prg = '1' or ld_chr = '1' or ld_ext = '1' then
        ld_a <= ld_a + 1; sum <= sum + unsigned(ld_d);
      end if;
      if who = LOAD and (phase = 26 or phase = 6) then
        if lx_rd = '1' then lx_q <= sd_b; end if;
        lx_wr <= '0'; lx_rd <= '0';
      end if;
      if ld_ext = '1' then lx_wr <= '1'; lx_a <= ld_a(22 downto 0); end if;

      if cs_s(1) = '1' then
        bitn <= "000"; byten <= "000"; sh_out <= x"00";
      elsif ck_s(2 downto 1) = "01" then              -- fronte di salita
        rx := sh_in(6 downto 0) & di_s(1);
        sh_in <= rx;
        bitn <= bitn + 1;
        if bitn = 7 then
          if byten /= 7 then byten <= byten + 1; end if;
          if byten = 0 then
            cmd <= rx;
            if rx = x"50" then sh_in <= x"00"; end if;
          else
            case cmd is
              when x"10" | x"20" =>
                if byten = 1 then ld_a(23 downto 8) <= x"00" & unsigned(rx);
                elsif byten = 2 then ld_a(7 downto 0) <= unsigned(rx);
                else
                  ld_d <= rx;
                  if cmd = x"10" then ld_prg <= '1'; else ld_chr <= '1'; end if;
                end if;
              when x"11" | x"70" =>
                if byten = 1 then    ld_a(23 downto 16) <= unsigned(rx);
                elsif byten = 2 then ld_a(15 downto 8) <= unsigned(rx);
                elsif byten = 3 then
                  ld_a(7 downto 0) <= unsigned(rx);
                  if cmd = x"70" then
                    lx_rd <= '1'; lx_a <= ld_a(22 downto 8) & unsigned(rx);
                  end if;
                elsif cmd = x"11" then
                  ld_d <= rx; ld_ext <= '1';
                end if;
              when x"60" =>
                if byten = 1 then    prg_mask <= rx(4 downto 0);
                elsif byten = 2 then chr_mask <= rx(4 downto 0);
                elsif byten = 3 then opt <= rx(5 downto 0); end if;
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
            when "001"  => sh_out <= x"4E";
            when "010"  => sh_out <= std_logic_vector(sum(15 downto 8));
            when others => sh_out <= std_logic_vector(sum(7 downto 0));
          end case;
        end if;
        if bitn = 0 and cmd = x"70" and byten >= 5 then
          sh_out <= lx_q; lx_rd <= '1'; lx_a <= lx_a + 1;
        end if;
      end if;
    end if;
  end process;

  --------------------------------------------------------------------------
  -- Memorie
  --------------------------------------------------------------------------
  prg : entity work.cart_ram generic map (15, "prg.mif")
    port map (clk, ld_prg, std_logic_vector(ld_a(14 downto 0)), ld_d, ra(14 downto 0), prg_q);

  -- banchi da 4 KB della grafica: disegno, scritture e letture della CPU
  chr_bd <= chr_b1 when chr_a(11) = '1' else chr_b0;
  chr_bw <= chr_b1 when chr_wa(12) = '1' else chr_b0;
  chr_bc <= chr_b1 when c7_a(12) = '1' else chr_b0;
  chr_am <= chr_bd(0) & chr_a(10 downto 0);
  lo_m <= x_lo when opt(2) = '1' else lo_q;
  hi_m <= x_hi when opt(2) = '1' else hi_q;

  cwa <= std_logic_vector(ld_a(12 downto 0)) when ld_chr = '1' else chr_bw(0) & chr_wa(11 downto 0);
  cwd <= ld_d when ld_chr = '1' else p_wd;
  chr_wx <= cwa(12 downto 4) & cwa(2 downto 0);
  we_lo <= (ld_chr or chr_we) and not cwa(3);
  we_hi <= (ld_chr or chr_we) and cwa(3);
  chr0 : entity work.cart_ram generic map (12, "chr_lo.mif")
    port map (clk, we_lo, chr_wx, cwd, chr_am, lo_q);
  chr1 : entity work.cart_ram generic map (12, "chr_hi.mif")
    port map (clk, we_hi, chr_wx, cwd, chr_am, hi_q);

  ram_we <= '1' when phase = 9 and w_q = '1' and ad_q(15 downto 13) = "000" else '0';
  wram : entity work.nes_ram generic map (11, 8)
    port map (clk, ram_we, ad_q(10 downto 0), do_q, clk, ra(10 downto 0), ram_q);

  --------------------------------------------------------------------------
  -- CPU a 1,79 MHz e bus. Ogni ciclo dura 28 colpi di clock:
  --   8 uscite della CPU registrate, 9 scrittura, 10-11 lettura, 27 avanza
  -- Turni della SDRAM: 10-18 CPU, 18-26 e 26-6 campioni, grafica, caricamento
  --------------------------------------------------------------------------
  cpu : entity work.T65
    port map (Mode => "00", BCD_en => '0', Res_n => cpu_rst_n, Enable => ce, Clk => clk,
              Rdy => rdy_q, IRQ_n => irq_n_q, NMI_n => nmi_n_q,
              R_W_n => cpu_rw, A => ad, DI => din_q, DO => cpu_do);

  p_wr  <= '1' when (phase = 9 and w_q = '1' and ad_q(15 downto 13) = "001")
                 or (phase = 19 and dma_rd = '1') else '0';
  p_rd  <= '1' when phase = 11 and w_q = '0' and dma_now = '0'
                and ra(15 downto 13) = "001" else '0';
  p_reg <= "100" when phase = 19 else ad_q(2 downto 0) when phase = 9 else ra(2 downto 0);
  p_wd  <= din_q when phase = 19 else do_q;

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
        when 18 =>
          if a_run = '1' then din_q <= sd_b; end if;
        -- i campioni sonori si leggono quando la CPU non usa la memoria
        when 14 =>
          dmc_get <= dmc_req and not opt(1);
          if dmc_req = '1' and opt(1) = '0' then ra <= '1' & dmc_a; end if;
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

  --------------------------------------------------------------------------
  -- Mapper e SDRAM. Indirizzo e dati si preparano un clock prima del turno
  -- e restano fermi; la risposta si legge sette clock dopo l'inizio.
  --------------------------------------------------------------------------
  m_any <= opt(0) or opt(4) or opt(5);
  m_wr <= '1' when phase = 9 and w_q = '1' and ad_q(15) = '1' and m_any = '1' else '0';
  m_hi <= dmc_a(14) when phase = 18 else ra(14);

  mapper : entity work.nes_mapper
    port map (clk, rst, opt(0), opt(4), opt(5), control(1), prg_mask, chr_mask,
              m_wr, w_last, ad_q(14 downto 13), do_q,
              m_hi, prg_b, chr_b0, chr_b1, mirror);

  sd_slot <= slot; sd_rd <= srd; sd_wr <= swr;
  sd_b <= sd_q(15 downto 8) when lane = '1' else sd_q(7 downto 0);

  next_who <= DMC  when phase = 18 and dmc_req = '1' and opt(1) = '1' else
              DRAW when dr_pend = '1' else
              CPU7 when c7_pend = '1' else
              LOAD when lx_wr = '1' or lx_rd = '1' else NONE;

  process (clk)
    variable x : unsigned(22 downto 0);
  begin
    if rising_edge(clk) then
      if phase = 10 then w_last <= w_q; end if;
      dr_rdy <= '0'; c7_rdy <= '0';

      if phase = 10 or phase = 18 or phase = 26 then slot_d <= '1'; else slot_d <= '0'; end if;
      if slot_d = '1' then slot <= not slot; end if;

      -- risposta del turno che finisce
      if phase = 26 or phase = 6 then
        if who = DRAW then
          x_lo <= sd_q(7 downto 0); x_hi <= sd_q(15 downto 8);
          dr_rdy <= '1';
        elsif who = CPU7 then
          c7_q <= sd_b; c7_rdy <= '1';
        end if;
        who <= NONE;
      end if;

      if phase = 10 then                              -- turno della CPU
        srd <= '0'; swr <= '0'; a_run <= '0';
        sd_d <= do_q & do_q; sd_be <= ra(0) & not ra(0); lane <= ra(0);
        if ra(15) = '1' then
          sd_a <= "0000" & prg_b & ra(13 downto 1);
          if opt(1) = '1' and (w_q = '0' or dma_now = '1') then srd <= '1'; a_run <= '1'; end if;
        else
          sd_a <= "10" & x"00" & ra(12 downto 1);
          if opt(3) = '1' and rst = '0' and ra(14 downto 13) = "11" then
            swr <= w_q and not dma_now;
            srd <= not w_q or dma_now; a_run <= not w_q or dma_now;
          end if;
        end if;
      elsif phase = 18 or phase = 26 then             -- gli altri due
        srd <= '0'; swr <= '0';
        who <= next_who;
        case next_who is
          when DMC =>
            srd <= '1'; lane <= dmc_a(0);
            sd_a <= "0000" & prg_b & dmc_a(13 downto 1);
          when DRAW =>
            srd <= '1'; sd_a <= "010000" & dr_a; dr_pend <= '0';
          when CPU7 =>
            srd <= '1'; lane <= c7_a(3); c7_pend <= '0';
            sd_a <= "010000" & chr_bc & c7_a(11 downto 4) & c7_a(2 downto 0);
          when LOAD =>
            srd <= lx_rd; swr <= lx_wr;
            x := lx_a;
            sd_d <= ld_d & ld_d;
            if x(22 downto 21) = "01" then            -- grafica: i due piani affiancati
              sd_a <= std_logic_vector(x(22 downto 4) & x(2 downto 0));
              lane <= x(3); sd_be <= x(3) & not x(3);
            else
              sd_a <= std_logic_vector(x(22 downto 1));
              lane <= x(0); sd_be <= x(0) & not x(0);
            end if;
          when others => null;
        end case;
      end if;

      -- nuove richieste della PPU
      if dr_req = '1' and opt(2) = '1' then
        dr_pend <= '1'; dr_a <= chr_bd & chr_a(10 downto 0);
      end if;
      if c7_req = '1' and opt(2) = '1' then
        c7_pend <= '1'; c7_a <= c7_ra;
      end if;
    end if;
  end process;

  dmc_xack <= '1' when phase = 26 and who = DMC else '0';
  dmc_ack  <= '1' when (phase = 16 and dmc_get = '1') or dmc_xack = '1' else '0';
  dmc_d    <= sd_b when opt(1) = '1' else prg_q;

  a_tick <= '1' when phase = 20 else '0';
  a_wr   <= '1' when phase = 9 and w_q = '1' and ad_q(15 downto 5) = x"40" & "000" else '0';
  a_rd   <= '1' when phase = 11 and w_q = '0' and dma_now = '0' and ra = x"4015" else '0';

  apu : entity work.nes_apu
    port map (clk, rst, a_tick, a_wr, a_rd, ad_q(4 downto 0), do_q, a_q, a_irq,
              dmc_req, dmc_a, dmc_ack, dmc_d, audio, audio_t);

  ppu : entity work.nes_ppu
    port map (clk, clk25, rst, mirror, control(2), p_wr, p_rd, p_reg, p_wd, ppu_q, nmi,
              chr_a, lo_m, hi_m, chr_we, chr_wa,
              opt(2), dr_req, dr_rdy, c7_req, c7_ra, c7_rdy, c7_q, r, g, b, hs, vs, de);
end architecture;
