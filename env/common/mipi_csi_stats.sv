// ----------------------------------------------------------------------------
// mipi_csi_stats.sv
// 用途：统计计数器（debug/回归报告用），由 checker/driver/monitor 更新。
// ----------------------------------------------------------------------------
class mipi_csi_stats extends uvm_object;
    int unsigned tx_items;
    int unsigned rx_items;
    int unsigned expected;    // M5P2a：checker 消费数（期望侧）
    int unsigned actual;      // M5P2a：checker 消费数（实际侧）
    int unsigned matched;
    int unsigned mismatch;
    int unsigned ecc_ok;
    int unsigned ecc_corrected;
    int unsigned ecc_bad;
    int unsigned crc_ok;
    int unsigned crc_bad;
    int unsigned long_pkts;
    int unsigned short_pkts;

    `uvm_object_utils(mipi_csi_stats)

    function new(string name = "mipi_csi_stats");
        super.new(name);
        reset();
    endfunction

    function void reset();
        tx_items = 0; rx_items = 0; expected = 0; actual = 0; matched = 0; mismatch = 0;
        ecc_ok = 0; ecc_corrected = 0; ecc_bad = 0;
        crc_ok = 0; crc_bad = 0; long_pkts = 0; short_pkts = 0;
    endfunction

    function string convert2string();
        return $sformatf("tx=%0d rx=%0d expected=%0d actual=%0d matched=%0d mismatch=%0d ecc(ok/cor/bad)=%0d/%0d/%0d crc(ok/bad)=%0d/%0d long=%0d short=%0d",
            tx_items, rx_items, expected, actual, matched, mismatch, ecc_ok, ecc_corrected, ecc_bad,
            crc_ok, crc_bad, long_pkts, short_pkts);
    endfunction
endclass
