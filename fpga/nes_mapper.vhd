-- Mapper della cartuccia: 0 (nessuno), 1 (MMC1), 2 (UxROM) e 3 (CNROM).
-- Trasforma gli indirizzi in banchi: PRG da 16 KB, CHR da 4 KB.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity nes_mapper is
  port (
    clk      : in  std_logic;
    rst      : in  std_logic;
    -- configurazione dal caricamento
    mmc1     : in  std_logic;                       -- al massimo uno dei tre
    uxrom    : in  std_logic;
    cnrom    : in  std_logic;
    vertical : in  std_logic;                       -- mirroring, tranne con MMC1
    prg_mask : in  std_logic_vector(4 downto 0);    -- numero di banchi - 1
    chr_mask : in  std_logic_vector(4 downto 0);
    -- scritture della CPU da $8000 in su; "again" = scrittura anche nel ciclo prima
    wr       : in  std_logic;
    again    : in  std_logic;
    wa       : in  std_logic_vector(1 downto 0);    -- bit 14-13 dell'indirizzo
    wd       : in  std_logic_vector(7 downto 0);
    -- banchi
    prg_hi   : in  std_logic;                       -- 0 = $8000, 1 = $C000
    prg_bank : out std_logic_vector(4 downto 0);
    chr0     : out std_logic_vector(4 downto 0);    -- grafica $0000-$0FFF
    chr1     : out std_logic_vector(4 downto 0);    -- grafica $1000-$1FFF
    -- 00 e 01 schermata unica, 10 verticale, 11 orizzontale
    mirror   : out std_logic_vector(1 downto 0));
end entity;

architecture rtl of nes_mapper is
  signal sh   : std_logic_vector(4 downto 0) := "10000";
  signal ctrl : std_logic_vector(4 downto 0) := "01100";
  signal c0, c1, p : std_logic_vector(4 downto 0) := (others => '0');
begin
  process (clk)
    variable x : std_logic_vector(4 downto 0);
  begin
    if rising_edge(clk) then
      if wr = '1' and uxrom = '1' then
        p <= wd(4 downto 0);                        -- banco da 16 KB a $8000
      elsif wr = '1' and cnrom = '1' then
        c0 <= wd(3 downto 0) & '0';                 -- 8 KB di grafica
      elsif wr = '1' and mmc1 = '1' and again = '0' then
        if wd(7) = '1' then
          sh <= "10000"; ctrl <= ctrl or "01100";
        else
          x := wd(0) & sh(4 downto 1);
          sh <= x;
          if sh(0) = '1' then                       -- quinto bit: registro completo
            sh <= "10000";
            case wa is
              when "00"   => ctrl <= x;
              when "01"   => c0 <= x;
              when "10"   => c1 <= x;
              when others => p <= x;
            end case;
          end if;
        end if;
      end if;
      if rst = '1' then
        sh <= "10000"; ctrl <= "01100";
        c0 <= (others => '0'); c1 <= (others => '0'); p <= (others => '0');
      end if;
    end if;
  end process;

  process (mmc1, uxrom, ctrl, p, c0, prg_hi, prg_mask)
    variable b : std_logic_vector(4 downto 0);
  begin
    if uxrom = '1' then
      b := p;
      if prg_hi = '1' then b := "11111"; end if;           -- $C000: sempre l'ultimo
    elsif mmc1 = '0' then
      b := "0000" & prg_hi;
    else
      -- le cartucce da 512 KB usano un bit della grafica per scegliere la meta'
      b := c0(4) & p(3 downto 0);
      if ctrl(3) = '0' then     b(0) := prg_hi;            -- 32 KB alla volta
      elsif ctrl(2) = '0' then
        if prg_hi = '0' then    b(3 downto 0) := "0000"; end if;
      elsif prg_hi = '1' then   b(3 downto 0) := "1111";
      end if;
    end if;
    prg_bank <= b and prg_mask;
  end process;

  process (mmc1, cnrom, ctrl, c0, c1, chr_mask) begin
    if mmc1 = '0' and cnrom = '0' then
      chr0 <= "00000"; chr1 <= "00001";
    elsif mmc1 = '1' and ctrl(4) = '1' then
      chr0 <= c0 and chr_mask; chr1 <= c1 and chr_mask;
    else
      chr0 <= (c0(4 downto 1) & '0') and chr_mask;
      chr1 <= (c0(4 downto 1) & '1') and chr_mask;
    end if;
  end process;

  mirror <= ctrl(1 downto 0) when mmc1 = '1' else '1' & not vertical;
end architecture;
