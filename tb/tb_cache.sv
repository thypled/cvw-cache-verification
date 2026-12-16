`timescale 1ps/1ps

module tb_cache;
    import cvw::*;

    localparam cvw_t P = '{
        XLEN:               64,
        LLEN:               64,
        AHBW:               64,
        BURST_EN:           1'b1,
        BPRED_TYPE:         cvw::BP_TWOBIT,
        CACHE_SRAMLEN:      128,
        USE_SRAM:           1'b0,
        ZICCLSM_SUPPORTED:  1'b0,
        default:            '0
    };

    localparam PA_BITS = 56;
    localparam LINELEN = 512;
    localparam NUMSETS = 64;
    localparam NUMWAYS = 4;
    localparam LOGBWPL = 3;
    localparam WORDLEN = 64;
    localparam MUXINTERVAL = 64;
    localparam READ_ONLY_CACHE = 0;
    localparam int unsigned NUM_BEATS = LINELEN / WORDLEN;
    localparam logic [LOGBWPL-1:0] LAST_BEAT = NUM_BEATS - 1;
    localparam logic [PA_BITS-1:0] TEST_LINE_ADDR = 56'h0000_0000_0000_0040;
    localparam logic [PA_BITS-1:0] TEST_LOAD_ADDR = 56'h0000_0000_0000_0048;
    localparam int unsigned LOAD_TIMEOUT_CYCLES = 64;
    localparam int unsigned OFFSET_BITS = $clog2(LINELEN / 8);
    localparam int unsigned WORD_OFFSET_BITS = $clog2(MUXINTERVAL / 8);

    logic                          clk;
    logic                          reset;
    logic                          Stall;
    logic                          FlushStage;
    logic                          InvalidateFlushStage;
    logic [1:0]                    CacheRW;
    logic                          FlushCache;
    logic                          InvalidateCache;
    logic [3:0]                    CMOpM;
    logic [11:0]                   NextSet;
    logic [PA_BITS-1:0]            PAdr;
    logic [WORDLEN/8-1:0]          ByteMask;
    logic [WORDLEN-1:0]            WriteData;
    logic                          CacheCommitted;
    logic                          CacheStall;
    logic [WORDLEN-1:0]            ReadDataWord;
    logic                          CacheMiss;
    logic                          CacheAccess;
    logic                          SelHPTW;
    logic                          CacheBusAck;
    logic                          SelBusBeat;
    logic [LOGBWPL-1:0]            BeatCount;
    logic [LINELEN-1:0]            FetchBuffer;
    logic [1:0]                    CacheBusRW;
    logic [PA_BITS-1:0]            CacheBusAdr;

    logic [WORDLEN-1:0]            returned_word;
    logic [WORDLEN-1:0] backing_mem [0:NUM_BEATS-1];
    logic [LINELEN-1:0] expected_line;

    typedef enum logic [1:0] {
        BUS_IDLE,
        BUS_FILL,
        BUS_ACK
    } bus_state_t;

    bus_state_t bus_state;

    logic                    pending_bus;
    logic [PA_BITS-1:0]      latched_bus_addr;
    logic [LOGBWPL-1:0]      responder_beat;

    integer fetch_request_count;
    integer fetch_ack_count;
    logic   fetch_seen;
    logic   refill_done;
    logic   same_line_hit_done;

        cache #(
        .P(P),
        .PA_BITS(PA_BITS), .LINELEN(LINELEN),
        .NUMSETS(NUMSETS), .NUMWAYS(NUMWAYS),
        .OFFSETLEN(OFFSET_BITS), .SETLEN($clog2(NUMSETS)),
        .LOGBWPL(LOGBWPL), .WORDLEN(WORDLEN),
        .MUXINTERVAL(MUXINTERVAL), .READ_ONLY_CACHE(READ_ONLY_CACHE)
    ) dut (
        .clk(clk),
        .reset(reset),
        .Stall(Stall),
        .FlushStage(FlushStage),
        .InvalidateFlushStage(InvalidateFlushStage),
        .CacheRW(CacheRW),
        .FlushCache(FlushCache),
        .InvalidateCache(InvalidateCache),
        .CMOpM(CMOpM),
        .NextSet(NextSet),
        .PAdr(PAdr),
        .ByteMask(ByteMask),
        .WriteData(WriteData),
        .CacheCommitted(CacheCommitted),
        .CacheStall(CacheStall),
        .ReadDataWord(ReadDataWord),
        .CacheMiss(CacheMiss),
        .CacheAccess(CacheAccess),
        .SelHPTW(SelHPTW),
        .CacheBusAck(CacheBusAck),
        .SelBusBeat(SelBusBeat),
        .BeatCount(BeatCount),
        .FetchBuffer(FetchBuffer),
        .CacheBusRW(CacheBusRW),
        .CacheBusAdr(CacheBusAdr)
    );

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end
    initial begin
        bus_responder();
    end

    task automatic reset_the_dut();
        reset                = 1'b1;
        Stall                = 1'b0;
        FlushStage           = 1'b0;
        InvalidateFlushStage = 1'b0;
        CacheRW              = 2'b00;
        FlushCache           = 1'b0;
        InvalidateCache      = 1'b0;
        CMOpM                = 4'b0000;
        NextSet              = '0;
        PAdr                 = '0;
        ByteMask             = '0;
        WriteData            = '0;
        SelHPTW              = 1'b0;
        repeat(3) @(posedge clk);    
        @(negedge clk);
        reset = '0;
    endtask
    task automatic cpu_load(
        input  logic [PA_BITS-1:0] addr,
        output logic [WORDLEN-1:0] data
    );
        int unsigned wait_cycles;

        @(negedge clk);
        CacheRW = 2'b00;
        NextSet = addr[11:0];

        @(negedge clk);
        PAdr = addr;
        CacheRW = 2'b10;

        wait_cycles = 0;
        do begin
            @(negedge clk);
            wait_cycles++;
            if (wait_cycles > LOAD_TIMEOUT_CYCLES)
                $fatal(1, "CPU load timeout at address %h", addr);
        end while (CacheStall || Stall);

        data = ReadDataWord;

        CacheRW   = 2'b00;
        PAdr      = '0;
        NextSet   = '0;
        ByteMask  = '0;
        WriteData = '0;
    endtask

    task automatic init_test_data();

        // Stimulus-side backing memory
        expected_line = '0;
        backing_mem[0] = 64'h1111_0000_0000_0000;
        backing_mem[1] = 64'h2222_0000_0000_0001;
        backing_mem[2] = 64'h3333_0000_0000_0002;
        backing_mem[3] = 64'h4444_0000_0000_0003;
        backing_mem[4] = 64'h5555_0000_0000_0004;
        backing_mem[5] = 64'h6666_0000_0000_0005;
        backing_mem[6] = 64'h7777_0000_0000_0006;
        backing_mem[7] = 64'h8888_0000_0000_0007;

        // Independent reference-side expected line
        expected_line[ 63:  0] = 64'h1111_0000_0000_0000;
        expected_line[127: 64] = 64'h2222_0000_0000_0001;
        expected_line[191:128] = 64'h3333_0000_0000_0002;
        expected_line[255:192] = 64'h4444_0000_0000_0003;
        expected_line[319:256] = 64'h5555_0000_0000_0004;
        expected_line[383:320] = 64'h6666_0000_0000_0005;
        expected_line[447:384] = 64'h7777_0000_0000_0006;
        expected_line[511:448] = 64'h8888_0000_0000_0007;

    endtask

    function automatic logic [WORDLEN-1:0] expected_word(
        input logic [PA_BITS-1:0] addr
    );
        logic [LOGBWPL-1:0] word_index;

        word_index = addr[OFFSET_BITS-1:WORD_OFFSET_BITS];
        expected_word = expected_line[word_index*WORDLEN +: WORDLEN];
    endfunction

    task automatic bus_responder();
        bus_state = BUS_IDLE;
        pending_bus = 1'b0;
        latched_bus_addr = '0;
        responder_beat = '0;

        fetch_ack_count = 0;
        fetch_request_count = 0;
        fetch_seen = 1'b0;
        refill_done = 1'b0;

        CacheBusAck = 1'b0;
        SelBusBeat = 1'b0;
        BeatCount = '0;
        FetchBuffer = '0;

        forever begin
            @(negedge clk);
            if (reset) begin
                bus_state = BUS_IDLE;
                pending_bus = 1'b0;
                latched_bus_addr = '0;
                responder_beat = '0;
                fetch_request_count = 0;
                fetch_ack_count = 0;
                fetch_seen = 1'b0;
                refill_done = 1'b0;

                CacheBusAck = 1'b0;
                SelBusBeat = 1'b0;
                BeatCount = '0;
                FetchBuffer = '0;
            end
            else begin
                CacheBusAck = 1'b0;

                if (CacheBusRW[0])
                    $fatal(1, "Unexpected bus write");

                case (bus_state) 
                    BUS_IDLE: begin
                        SelBusBeat = 1'b0;
                        BeatCount = '0;

                        if (CacheBusRW == 2'b10) begin
                            pending_bus = 1;
                            latched_bus_addr = CacheBusAdr;
                            responder_beat = '0;
                            fetch_seen = 1'b1;

                            fetch_request_count++;

                            if (CacheBusAdr[OFFSET_BITS-1:0] != '0) begin
                                $fatal(1,
                                "Unaligned CacheBusAdr: %h",
                                CacheBusAdr);
                            end
                            bus_state = BUS_FILL;
                        end
                    end

                    BUS_FILL: begin
                        SelBusBeat = 1'b0;
                        BeatCount = responder_beat;

                        FetchBuffer[responder_beat*WORDLEN +: WORDLEN]
                        = backing_mem[responder_beat];

                        if (responder_beat == LAST_BEAT) begin
                            CacheBusAck = 1'b1;
                            refill_done = 1'b1;

                            fetch_ack_count++;

                            bus_state = BUS_ACK;
                        end
                        else begin
                            responder_beat++;
                        end
                    end

                    BUS_ACK: begin
                        CacheBusAck = 1'b0;
                        SelBusBeat = 1'b0;
                        BeatCount = '0;

                        pending_bus = 0;
                        bus_state = BUS_IDLE;
                    end
                endcase
            end
        end
    endtask

    assert property (@(posedge clk) disable iff (reset)
        !$isunknown(CacheBusRW) && $onehot0(CacheBusRW)
    ) else $fatal(1, "Illegal CacheBusRW value: %b", CacheBusRW);

    assert property (@(posedge clk) disable iff (reset)
        !CacheBusRW[0]
    ) else $fatal(1, "Unexpected bus write: %b", CacheBusRW);

    assert property (@(posedge clk) disable iff (reset)
        (|CacheBusRW) |-> (CacheBusAdr[OFFSET_BITS-1:0] == '0)
    ) else $fatal(1, "Unaligned CacheBusAdr: %h", CacheBusAdr);

    cover property (@(posedge clk) disable iff (reset)
        fetch_seen ##[1:16] refill_done ##[1:32] same_line_hit_done
    );

    initial begin
        same_line_hit_done = 1'b0;
        init_test_data();
        reset_the_dut();

        cpu_load(TEST_LOAD_ADDR, returned_word);
        if (returned_word !== expected_word(TEST_LOAD_ADDR))
            $fatal(1, "First load mismatch: got=%h expected=%h",
                   returned_word, expected_word(TEST_LOAD_ADDR));
        if (fetch_request_count != 1)
            $fatal(1, "Expected one fetch, got %0d", fetch_request_count);
        if (fetch_ack_count != 1)
            $fatal(1, "Expected one fetch ACK, got %0d", fetch_ack_count);
        if (latched_bus_addr !== TEST_LINE_ADDR)
            $fatal(1, "Wrong fetch address: got=%h expected=%h",
                   latched_bus_addr, TEST_LINE_ADDR);
        if (pending_bus)
            $fatal(1, "Bus transaction remains pending after first load");

        if (!fetch_seen || !refill_done)
            $fatal(1, "Fetch/refill event was not observed");

        cpu_load(TEST_LOAD_ADDR, returned_word);
        if (returned_word !== expected_word(TEST_LOAD_ADDR))
            $fatal(1, "Same-line hit mismatch: got=%h expected=%h",
                   returned_word, expected_word(TEST_LOAD_ADDR));
        if (fetch_request_count != 1)
            $fatal(1, "Same-line hit caused an unexpected fetch");
        if (fetch_ack_count != 1)
            $fatal(1, "Same-line hit caused an unexpected fetch ACK");
        if (pending_bus)
            $fatal(1, "Bus transaction remains pending after same-line hit");

        same_line_hit_done = 1'b1;
        $display("PASS: SV01 clean load miss, refill, and same-line hit");
        $finish;
    end

endmodule
