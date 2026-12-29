-- Collegamento del NES ai pin della MKR Vidor 4000.
library ieee;
use ieee.std_logic_1164.all;

entity nes_top is
  port (
    CLOCK    : in  std_logic;                       -- 48 MHz dal SAMD21
    SPI_CS_N : in  std_logic;                       -- D7
    SPI_MOSI : in  std_logic;                       -- D8
    SPI_SCK  : in  std_logic;                       -- D9
    SPI_MISO : out std_logic;                       -- D10
    HDMI_TX  : out std_logic_vector(2 downto 0);
    HDMI_CLK : out std_logic);
end entity;

architecture rtl of nes_top is
  component nes_pll is
    port (clk48 : in std_logic; clk50, clk125, clk25 : out std_logic);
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
  signal clk50, clk125, clk25 : std_logic;
  signal r, g, b : std_logic_vector(7 downto 0);
  signal hs, vs, de, miso, oe, audio_t : std_logic;
  signal audio : std_logic_vector(15 downto 0);
begin
  pll : nes_pll port map (CLOCK, clk50, clk125, clk25);

  core : entity work.nes_core
    port map (clk50, clk25, SPI_CS_N, SPI_SCK, SPI_MOSI, miso, oe, r, g, b, hs, vs, de,
              audio, audio_t);

  SPI_MISO <= miso when oe = '1' else 'Z';

  video : video_out
    port map (clk25, clk125, r, g, b, hs, vs, de, audio, audio_t, HDMI_TX, HDMI_CLK);
end architecture;
