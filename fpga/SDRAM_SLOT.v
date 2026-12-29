/*
 * Controller SDRAM a turni fissi (Alliance AS4C4M16SA-7, 8 MB, 75 MHz).
 *
 * Il core lavora a 50 MHz e apre un turno (almeno 12 clock a 75 MHz)
 * cambiando iSLOT; indirizzo e dati sono pronti un clock prima e restano
 * fermi. Una lettura restituisce due parole vicine, pronte prima della fine
 * del turno. Nei turni vuoti si rinfresca la memoria quando serve.
 *
 * I due clock vengono dallo stesso PLL, quindi i passaggi sono sincroni.
 * Tempi e cattura dei dati sono quelli gia' provati sulla scheda con il
 * progetto vidor4000-c64.
 */
module SDRAM_SLOT
(
    input             iCLK,         // 75 MHz
    input             iRESET,

    input             iSLOT,        // cambia all'inizio di ogni turno
    input             iREAD,
    input             iWRITE,
    input      [21:0] iADDR,        // parola: banco 2, riga 12, colonna 8
    input      [15:0] iDATA,
    input      [1:0]  iBE,          // byte da scrivere
    output reg [31:0] oDATA,        // {seconda parola, prima parola}
    output reg        oINIT_DONE,

    output reg [11:0] oSDRAM_ADDR,
    output reg [1:0]  oSDRAM_BA,
    output reg        oSDRAM_CKE,
    output            oSDRAM_CSn,
    output            oSDRAM_RASn,
    output            oSDRAM_CASn,
    output            oSDRAM_WEn,
    output reg [1:0]  oSDRAM_DQM,
    inout      [15:0] bSDRAM_DQ
);

    // {CS#, RAS#, CAS#, WE#}
    localparam [3:0] NOP     = 4'b0111, PRECHARGE = 4'b0010,
                     REFRESH = 4'b0001, MODE      = 4'b0000,
                     ACTIVE  = 4'b0011, READ      = 4'b0101,
                     WRITE   = 4'b0100;

    // 4096 righe ogni 64 ms: una ogni 15,6 us (1171 clock). Piu' spesso,
    // per recuperare le attese mentre si disegna una riga
    localparam [10:0] REFRESH_AFTER = 11'd300;

    reg [3:0]  rCMD;
    assign {oSDRAM_CSn, oSDRAM_RASn, oSDRAM_CASn, oSDRAM_WEn} = rCMD;

    reg [15:0] rDQ_OUT;
    reg        rDQ_OE;
    assign bSDRAM_DQ = rDQ_OE ? rDQ_OUT : 16'hzzzz;

    // DQ si legge sul fronte di discesa, quando il dato e' stabile
    reg [15:0] rCAPTURE;
    always @(negedge iCLK)
        rCAPTURE <= bSDRAM_DQ;

    reg [14:0] rINIT;               // accensione: 250 us, poi i comandi
    reg [3:0]  rT;                  // clock dentro il turno
    reg        rSLOT_IN, rSLOT;
    reg        rREADING, rWRITING;
    reg [10:0] rREFRESH;

    wire wSTART = (rSLOT_IN != rSLOT);

    always @(posedge iCLK)
    begin
        rCMD   <= NOP;
        rDQ_OE <= 1'b0;
        rSLOT_IN <= iSLOT;
        rSLOT  <= rSLOT_IN;

        if (iRESET)
        begin
            rINIT      <= 15'd0;
            rT         <= 4'd15;
            rREADING   <= 1'b0;
            rWRITING   <= 1'b0;
            rREFRESH   <= 11'd0;
            oINIT_DONE <= 1'b0;
            oSDRAM_CKE <= 1'b0;
            oSDRAM_DQM <= 2'b11;
            oSDRAM_BA  <= 2'd0;
            oSDRAM_ADDR <= 12'd0;
        end
        else if (!oINIT_DONE)
        begin
            rINIT <= rINIT + 1'b1;

            case (rINIT)
                15'd17990: oSDRAM_CKE <= 1'b1;
                15'd18010: begin rCMD <= PRECHARGE; oSDRAM_ADDR <= 12'h400; end
                // due parole per lettura, CAS 2, scrittura singola
                15'd18020: begin rCMD <= MODE; oSDRAM_ADDR <= 12'h221; end
                15'd18030: rCMD <= REFRESH;
                15'd18045: rCMD <= REFRESH;
                15'd18060:
                begin
                    oINIT_DONE <= 1'b1;
                    oSDRAM_DQM <= 2'b00;
                end
                default: ;
            endcase
        end
        else
        begin
            if (rREFRESH != 11'h7FF)
                rREFRESH <= rREFRESH + 1'b1;

            if (wSTART)
            begin
                rT       <= 4'd1;
                rREADING <= iREAD;
                rWRITING <= iWRITE;

                if (iREAD || iWRITE)
                begin
                    rCMD        <= ACTIVE;
                    oSDRAM_BA   <= iADDR[21:20];
                    oSDRAM_ADDR <= iADDR[19:8];
                end
                else if (rREFRESH >= REFRESH_AFTER)
                begin
                    rCMD     <= REFRESH;
                    rREFRESH <= 11'd0;
                end
            end
            else
            begin
                if (rT != 4'd15)
                    rT <= rT + 1'b1;

                if (rWRITING && rT == 4'd2)
                begin
                    rDQ_OUT    <= iDATA;
                    rDQ_OE     <= 1'b1;
                    oSDRAM_DQM <= ~iBE;
                end

                if (rT == 4'd3 && (rREADING || rWRITING))
                begin
                    rCMD        <= rWRITING ? WRITE : READ;
                    rDQ_OE      <= rWRITING;
                    // A10 = 1: la riga si chiude da sola
                    oSDRAM_ADDR <= {4'b0100, iADDR[7:0]};
                end

                if (rT == 4'd4)
                    oSDRAM_DQM <= 2'b00;

                if (rREADING && rT == 4'd6)
                    oDATA[15:0]  <= rCAPTURE;
                if (rREADING && rT == 4'd7)
                    oDATA[31:16] <= rCAPTURE;
            end
        end
    end

endmodule
