-- Collegamento del NES ai pin della MKR Vidor 4000.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity nes_top is
  port (
    CLOCK    : in  std_logic;                       -- 48 MHz dal SAMD21
    SPI_CS_N : in  std_logic;                       -- D7
    SPI_MOSI : in  std_logic;                       -- D8
    SPI_SCK  : in  std_logic;                       -- D9
    SPI_MISO : out std_logic;                       -- D10
    HDMI_TX  : out std_logic_vector(2 downto 0);
    HDMI_CLK : out std_logic;
    SDRAM_CLK  : out std_logic;
    SDRAM_CKE  : out std_logic;
    SDRAM_CSN, SDRAM_RASN, SDRAM_CASN, SDRAM_WEN : out std_logic;
    SDRAM_ADDR : out std_logic_vector(11 downto 0);
    SDRAM_BA   : out std_logic_vector(1 downto 0);
    SDRAM_DQM  : out std_logic_vector(1 downto 0);
    SDRAM_DQ   : inout std_logic_vector(15 downto 0));
end entity;

architecture rtl of nes_top is
  component nes_pll is
    port (clk48 : in std_logic; clk50, clk125, clk25, clk75, clk75n : out std_logic);
  end component;
  component SDRAM_SLOT is
    port (
      iCLK, iRESET, iSLOT, iREAD, iWRITE : in std_logic;
      iADDR : in std_logic_vector(21 downto 0);
      iDATA : in std_logic_vector(15 downto 0);
      iBE   : in std_logic_vector(1 downto 0);
      oDATA : out std_logic_vector(31 downto 0);
      oINIT_DONE  : out std_logic;
      oSDRAM_ADDR : out std_logic_vector(11 downto 0);
      oSDRAM_BA   : out std_logic_vector(1 downto 0);
      oSDRAM_CKE, oSDRAM_CSn, oSDRAM_RASn, oSDRAM_CASn, oSDRAM_WEn : out std_logic;
      oSDRAM_DQM  : out std_logic_vector(1 downto 0);
      bSDRAM_DQ   : inout std_logic_vector(15 downto 0));
  end component;
  component video_out is
    port (
      clk_pixel, clk_bit : in std_logic;
      r, g, b    : in std_logic_vector(7 downto 0);
      hs, vs, de : in std_logic;
      audio      : in std_logic_vector(15 downto 0);
      audio_t    : in std_logic;
      tmds       : out std_logic_vector(2 downto 0);
      tmds_clk   : out std_logic);
  end component;
  signal clk50, clk125, clk25, clk75, clk75n : std_logic;
  signal sd_slot, sd_rd, sd_wr : std_logic;
  signal sd_a : std_logic_vector(21 downto 0);
  signal sd_d : std_logic_vector(15 downto 0);
  signal sd_be : std_logic_vector(1 downto 0);
  signal sd_q : std_logic_vector(31 downto 0);
  signal wait_n : unsigned(7 downto 0) := (others => '0');
  signal sd_rst : std_logic := '1';
  signal r, g, b : std_logic_vector(7 downto 0);
  signal hs, vs, de, miso, oe, audio_t : std_logic;
  signal audio : std_logic_vector(15 downto 0);
begin
  pll : nes_pll port map (CLOCK, clk50, clk125, clk25, clk75, clk75n);

  core : entity work.nes_core
    port map (clk50, clk25, SPI_CS_N, SPI_SCK, SPI_MOSI, miso, oe, r, g, b, hs, vs, de,
              audio, audio_t,
              sd_slot, sd_rd, sd_wr, sd_a, sd_d, sd_be, sd_q(15 downto 0));

  process (clk75) begin
    if rising_edge(clk75) then
      if wait_n /= 255 then wait_n <= wait_n + 1; else sd_rst <= '0'; end if;
    end if;
  end process;

  sdram : SDRAM_SLOT
    port map (clk75, sd_rst, sd_slot, sd_rd, sd_wr, sd_a, sd_d, sd_be, sd_q, open,
              SDRAM_ADDR, SDRAM_BA, SDRAM_CKE, SDRAM_CSN, SDRAM_RASN, SDRAM_CASN,
              SDRAM_WEN, SDRAM_DQM, SDRAM_DQ);
  SDRAM_CLK <= clk75n;

  SPI_MISO <= miso when oe = '1' else 'Z';

  video : video_out
    port map (clk25, clk125, r, g, b, hs, vs, de, audio, audio_t, HDMI_TX, HDMI_CLK);
end architecture;
